//
//  MockReminderScheduler.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

@MainActor
final class MockReminderScheduler: ReminderScheduling {
    // MARK: - Properties

    var authorization: ReminderAuthorization = .granted
    var requestAuthorizationResult = true
    var pendingCount = 0
    var schedulingError: (any Error)?
    private(set) var requestAuthorizationCallCount = 0
    private(set) var scheduled: [(content: ReminderContent, fireDate: Date)] = []
    var onAuthorizationStatus: (() -> Void)?
    var onRequestAuthorization: (() -> Void)?
    /// Suspends `authorizationStatus()` until it returns, standing in for a slow notification service.
    var authorizationStatusGate: (() async -> Void)?

    // MARK: - ReminderScheduling

    func authorizationStatus() async -> ReminderAuthorization {
        onAuthorizationStatus?()
        await authorizationStatusGate?()
        return authorization
    }

    func requestAuthorization() async -> Bool {
        requestAuthorizationCallCount += 1
        onRequestAuthorization?()
        return requestAuthorizationResult
    }

    func pendingNotificationCount() async -> Int {
        pendingCount
    }

    func schedule(_ content: ReminderContent, fireDate: Date) async throws -> String {
        if let schedulingError { throw schedulingError }
        scheduled.append((content, fireDate))
        return "reminder-\(scheduled.count)"
    }
}
