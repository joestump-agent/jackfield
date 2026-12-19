//
//  KagentConnectivityManager.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import Network
#if os(macOS)
import AppKit
#endif

// MARK: - KagentConnectivityEvent

/// A moment when an open kagent stream can have died without a word while the scene stayed
/// exactly as it was, which is when a chat should catch up with its run.
nonisolated enum KagentConnectivityEvent: Equatable, Sendable {
    /// The Mac came back from sleep, which does not move `scenePhase`.
    case systemWoke
    /// A satisfied network path moved to other interfaces, as a Wi-Fi to cellular handoff or a
    /// VPN going up or down does. No platform reports this in the scene's phase.
    case networkPathChanged
}

/// One report of what the system says about its connection. `NWPath` belongs to the system and
/// cannot be made in a test, so the monitor hands on this instead.
nonisolated struct KagentNetworkPath: Equatable, Sendable {
    /// Whether the path can carry a connection at all.
    let isSatisfied: Bool
    /// The names of the interfaces that do, which is what a handoff changes.
    let interfaceNames: Set<String>

    init(isSatisfied: Bool, interfaceNames: Set<String>) {
        self.isSatisfied = isSatisfied
        self.interfaceNames = interfaceNames
    }

    init(_ path: NWPath) {
        self.init(
            isSatisfied: path.status == .satisfied,
            interfaceNames: Set(path.availableInterfaces.map(\.name))
        )
    }
}

// MARK: - KagentConnectivityMonitoring

/// Delivers the connectivity events kagent chats catch up on. Behind a protocol so a view
/// model can be tested with a monitor a test drives instead of the system.
@MainActor
protocol KagentConnectivityMonitoring: AnyObject {
    /// The coalesced events. The stream has one reader, the view model that owns the monitor.
    var events: AsyncStream<KagentConnectivityEvent> { get }

    /// Begins watching the system. Asking twice watches once.
    func start()

    /// Stops watching and lets go of an event that was still waiting to coalesce. A monitor
    /// that is dropped without this stops watching all the same.
    func stop()
}

// MARK: - KagentConnectivityManager

/// Watches the system for the moments `scenePhase` stays silent on: the Mac waking from sleep,
/// and a satisfied path moving to other interfaces. The stream's URL session gives up only
/// after an hour without a byte (`KagentHTTPClient.streamIdleTimeout`), so without these events
/// a chat goes on waiting for a connection the system has already thrown away.
///
/// Changes are not delivered as they land: a wake and the handoff it causes report themselves
/// several times over a second or so, and one catch-up wants to see the server with the network
/// settled rather than mid-switch. So a change opens a short window, a later change reopens it,
/// and one event goes out once the system has been quiet for the coalescing interval.
@MainActor
final class KagentConnectivityManager: KagentConnectivityMonitoring {
    // MARK: - Properties

    /// How long the system has to hold still before a change is reported. Injectable, so a test
    /// does not wait out the real window.
    nonisolated static let defaultCoalescingInterval: Duration = .seconds(1)
    private let coalescingInterval: Duration

    let events: AsyncStream<KagentConnectivityEvent>
    private let continuation: AsyncStream<KagentConnectivityEvent>.Continuation

    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "wtf.stump.jackfield.kagent.connectivity")
    /// The interfaces the last satisfied path reported, `nil` while the path could not connect.
    private var lastInterfaces: Set<String>?
    /// Whether the monitor has reported at all. The first report is only the baseline the app
    /// began on, which no stream can have died through.
    private var hasBaseline = false
    private var isWatching = false
    /// The event waiting out the coalescing window, which is the newest trigger seen.
    private var pendingEvent: KagentConnectivityEvent?
    private var coalescingTask: Task<Void, Never>?
    #if os(macOS)
    private var wakeObserver: (any NSObjectProtocol)?
    #endif

    // MARK: - Init

    init(coalescingInterval: Duration = KagentConnectivityManager.defaultCoalescingInterval) {
        self.coalescingInterval = coalescingInterval
        let (stream, continuation) = AsyncStream<KagentConnectivityEvent>.makeStream()
        self.events = stream
        self.continuation = continuation
    }

    isolated deinit {
        stop()
        continuation.finish()
    }

    // MARK: - KagentConnectivityMonitoring

    func start() {
        guard !isWatching else { return }
        isWatching = true

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let reading = KagentNetworkPath(path)
            Task { @MainActor in self?.note(reading) }
        }
        pathMonitor.start(queue: pathQueue)

        #if os(macOS)
        // Sleep and wake leave `scenePhase` alone on the Mac, so the workspace's notice is the
        // only word an app gets that its streams rode through a sleep.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in self?.noteSystemWoke() }
        }
        #endif
    }

    func stop() {
        coalescingTask?.cancel()
        coalescingTask = nil
        pendingEvent = nil
        guard isWatching else { return }
        isWatching = false
        pathMonitor.cancel()
        #if os(macOS)
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        #endif
    }

    // MARK: - Reporting

    /// One report of the network path: what the system monitor delivers, and the seam a test
    /// reports through, since no test can move a real interface. A satisfied path that moved to
    /// other interfaces, or came back after falling over, is a reason to catch up: a stream rode
    /// the connection that ended either way. A path that is down asks for nothing yet, since no
    /// server can be reached on it.
    func note(_ path: KagentNetworkPath) {
        guard path.isSatisfied else {
            hasBaseline = true
            lastInterfaces = nil
            return
        }
        let previous = lastInterfaces
        lastInterfaces = path.interfaceNames
        guard hasBaseline else {
            hasBaseline = true
            return
        }
        guard previous != path.interfaceNames else { return }
        coalesce(.networkPathChanged)
    }

    /// The Mac came back from sleep. The wake notice delivers this on macOS, and a test reports
    /// the same way, since none can put the machine to sleep.
    func noteSystemWoke() {
        coalesce(.systemWoke)
    }

    // MARK: - Private

    /// Opens the quiet window for this trigger, closing whatever was waiting. One wake and the
    /// handoff it causes, reported a breath apart, are therefore one catch-up.
    private func coalesce(_ event: KagentConnectivityEvent) {
        pendingEvent = event
        coalescingTask?.cancel()
        let interval = coalescingInterval
        coalescingTask = Task { [weak self] in
            do {
                try await Task.sleep(for: interval)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, let event = self.pendingEvent else { return }
            self.coalescingTask = nil
            self.pendingEvent = nil
            self.continuation.yield(event)
        }
    }
}
