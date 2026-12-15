//
//  MockRemindersProvider.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

@MainActor
final class MockRemindersProvider: RemindersProviding {
    // MARK: - Properties

    var authorization: ReminderAuthorization = .granted
    var requestAuthorizationResult = true
    var reminders: [ReminderSnapshot] = []
    var fetchError: (any Error)?
    private(set) var requestAuthorizationCallCount = 0
    private(set) var requestedLists: [String?] = []
    var onAuthorizationStatus: (() -> Void)?
    var onRequestAuthorization: (() -> Void)?

    // MARK: - RemindersProviding

    func authorizationStatus() async -> ReminderAuthorization {
        onAuthorizationStatus?()
        return authorization
    }

    func requestAuthorization() async -> Bool {
        requestAuthorizationCallCount += 1
        onRequestAuthorization?()
        return requestAuthorizationResult
    }

    func incompleteReminders(list: String?) async throws -> [ReminderSnapshot] {
        if let fetchError { throw fetchError }
        requestedLists.append(list)
        return reminders
    }
}
