//
//  MemoryCloudSyncScheduler.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Syncs Memory Cloud when the app opens and at a fixed interval until it goes to the background.
/// Every window shares one instance, so several open windows do not multiply the requests.
@MainActor
final class MemoryCloudSyncScheduler {
    // MARK: - Properties

    static let shared = MemoryCloudSyncScheduler()

    private let memoryManager: MemoryManagerProtocol
    private let interval: Duration
    private let minimumGap: Duration
    private let clock = ContinuousClock()
    private var lastSync: ContinuousClock.Instant?

    // MARK: - Init

    init(
        memoryManager: MemoryManagerProtocol = MemoryManager(),
        interval: Duration = .seconds(300),
        minimumGap: Duration = .seconds(60)
    ) {
        self.memoryManager = memoryManager
        self.interval = interval
        self.minimumGap = minimumGap
    }

    // MARK: - Public

    /// Runs until the calling task is cancelled.
    func run() async {
        while !Task.isCancelled {
            await synchronizeIfDue()
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }

    // MARK: - Private

    /// A failed sync marks the unsent memories and the next one tries again, so it needs no alert.
    private func synchronizeIfDue() async {
        if let lastSync, clock.now - lastSync < minimumGap { return }
        lastSync = clock.now
        do {
            try await memoryManager.synchronizeMemoryCloud()
        } catch {
            LogManager.warning("Memory Cloud sync failed: \(error.localizedDescription)")
        }
    }
}
