//
//  KagentConnectivityManagerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How the connectivity monitor reads the system's reports: the first path is a baseline rather
/// than a change, a satisfied path moving to other interfaces asks for a catch-up, and a burst of
/// changes opens and reopens the quiet window so one event goes out. Path reports arrive through
/// `note`, the seam the real `NWPathMonitor` delivers to; no test watches the real system.
@MainActor
final class KagentConnectivityManagerTests: XCTestCase {
    // MARK: - Tests

    func test_note_firstPath_publishesNothing() async throws {
        // Given a monitor whose first report is the path the app began on.
        let sut = makeSUT()

        // When
        sut.note(Self.wifi)

        // Then: the baseline is not a change any stream could have died through.
        await waitPastTheWindow()
        XCTAssertEqual(collected, [])
    }

    func test_note_pathRepeated_publishesNothing() async throws {
        // Given
        let sut = makeSUT()
        sut.note(Self.wifi)

        // When
        sut.note(Self.wifi)
        sut.note(Self.wifi)

        // Then
        await waitPastTheWindow()
        XCTAssertEqual(collected, [])
    }

    func test_note_satisfiedPathMovesToOtherInterfaces_publishesOneChange() async throws {
        // Given
        let sut = makeSUT()
        sut.note(Self.wifi)

        // When: a handoff to cellular, which moves no scene phase.
        sut.note(Self.cellular)

        // Then
        await waitUntil { self.collected == [.networkPathChanged] }
    }

    func test_note_pathFallsOverAndReturns_publishesTheReturnAsOneChange() async throws {
        // Given
        let sut = makeSUT()
        sut.note(Self.wifi)

        // When the connection is lost, and back on the same interfaces a breath later.
        sut.note(Self.down)
        await waitPastTheWindow()
        XCTAssertEqual(collected, [])

        // Then: the return is the catch-up, since whatever the chat streamed over died with the
        // path. The drop itself asks nothing of a server that cannot be reached.
        sut.note(Self.wifi)
        await waitUntil { self.collected == [.networkPathChanged] }
    }

    func test_note_rapidInterfaceChanges_publishOneEvent() async throws {
        // Given
        let sut = makeSUT()
        sut.note(Self.wifi)

        // When: a handoff that reports several paths as it settles, and a VPN coming up over it.
        sut.note(Self.wifiAndCellular)
        sut.note(Self.cellular)
        sut.note(Self.cellularWithVpn)

        // Then: one event for the whole burst, of the last change seen.
        await waitUntil { self.collected == [.networkPathChanged] }
        await waitPastTheWindow()
        XCTAssertEqual(collected, [.networkPathChanged])
    }

    func test_noteSystemWoke_publishesTheWake() async throws {
        // Given a monitor that has seen its baseline.
        let sut = makeSUT()
        sut.note(Self.wifi)

        // When: the Mac comes back from a sleep that left `scenePhase` alone.
        sut.noteSystemWoke()

        // Then
        await waitUntil { self.collected == [.systemWoke] }
    }

    func test_noteSystemWoke_thenTheHandoffItCauses_publishesOneCatchUp() async throws {
        // Given
        let sut = makeSUT()
        sut.note(Self.wifi)

        // When: the wake notice arrives, and the path report the same wake causes right after.
        sut.noteSystemWoke()
        sut.note(Self.cellular)

        // Then: each trigger reopens the quiet window, so the two are one catch-up.
        await waitUntil { self.collected.count == 1 }
        await waitPastTheWindow()
        XCTAssertEqual(collected, [.networkPathChanged])
    }

    func test_stop_dropsTheEventStillWaitingToCoalesce() async throws {
        // Given an event that has just been triggered and has not met the quiet window yet.
        let sut = makeSUT()
        sut.note(Self.wifi)
        sut.noteSystemWoke()

        // When
        sut.stop()

        // Then
        await waitPastTheWindow()
        XCTAssertEqual(collected, [])
    }

    func test_note_afterTheQuietWindowCloses_publishesAgainForAFreshChange() async throws {
        // Given
        let sut = makeSUT()
        sut.note(Self.wifi)

        // When: one handoff, and the window closes on it.
        sut.note(Self.cellular)
        await waitUntil { self.collected == [.networkPathChanged] }

        // When: a second, later handoff within the same session.
        sut.note(Self.cellularWithVpn)

        // Then: it is its own reason to catch up, once its window closes.
        await waitUntil { self.collected == [.networkPathChanged, .networkPathChanged] }
    }

    // MARK: - Setup

    override func tearDown() async throws {
        collectorTask?.cancel()
        collectorTask = nil
        collected = []
        try await super.tearDown()
    }

    // MARK: - Private

    /// A window short enough that the waits bound themselves, yet real: the monitor coalesces
    /// reports that arrive within it, and these tests deliver them by hand.
    private let coalescingInterval = Duration.milliseconds(20)

    private static let wifi = KagentNetworkPath(isSatisfied: true, interfaceNames: ["en0"])
    private static let cellular = KagentNetworkPath(isSatisfied: true, interfaceNames: ["pdp_ip0"])
    private static let wifiAndCellular = KagentNetworkPath(isSatisfied: true, interfaceNames: ["en0", "pdp_ip0"])
    private static let cellularWithVpn = KagentNetworkPath(isSatisfied: true, interfaceNames: ["pdp_ip0", "utun4"])
    private static let down = KagentNetworkPath(isSatisfied: false, interfaceNames: [])

    private var collected: [KagentConnectivityEvent] = []
    private var collectorTask: Task<Void, Never>?

    /// A monitor that never starts the real watch, so only these reports reach it.
    private func makeSUT() -> KagentConnectivityManager {
        let sut = KagentConnectivityManager(coalescingInterval: coalescingInterval)
        let events = sut.events
        collectorTask = Task { [weak self] in
            for await event in events {
                self?.collected.append(event)
            }
        }
        return sut
    }

    /// Lets a scheduled window close and its event, if any, be collected.
    private func waitPastTheWindow() async {
        for _ in 0..<5 {
            try? await Task.sleep(for: coalescingInterval)
        }
        await settle()
    }

    private func settle() async {
        for _ in 0..<400 {
            await Task.yield()
        }
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The monitor did not publish the expected events", file: file, line: line)
    }
}
