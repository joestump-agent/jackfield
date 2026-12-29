//
//  GetRemindersTool.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import EventKit
import Foundation

// MARK: - ReminderSnapshot

nonisolated struct ReminderSnapshot: Equatable, Sendable {
    let title: String
    let listName: String
    let dueDateComponents: DateComponents?
    let notes: String?
}

// MARK: - RemindersProviding

protocol RemindersProviding: Sendable {
    func authorizationStatus() async -> ReminderAuthorization
    func requestAuthorization() async -> Bool
    /// Returns the incomplete reminders, optionally limited to one list matched case-insensitively.
    func incompleteReminders(list: String?) async throws -> [ReminderSnapshot]
}

// MARK: - GetRemindersTool

struct GetRemindersTool: ChatToolProtocol {
    // MARK: - Properties

    nonisolated static let name = "get_reminders"

    /// Upper bound on the number of reminders returned in one result.
    nonisolated static let maximumReminders = 100
    /// Upper bound on the notes of a single reminder included in one result.
    nonisolated static let maximumNotesLength = 500

    private let provider: any RemindersProviding
    private let calendar: Calendar
    private let isAuthorized: @MainActor @Sendable () -> Bool

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: Self.name,
                description: "Returns the user's incomplete reminders from the Reminders app, " +
                    "optionally filtered by list. Use it when the user asks about their reminders or to-dos.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "list": ToolParameterProperty(
                            type: "string",
                            description: "Only return reminders from this reminder list, matched case-insensitively " +
                                "against the list names. Omit to search all lists."
                        )
                    ],
                    required: []
                )
            )
        )
    }

    /// Advertised until the user denies Reminders access. An undecided prompt stays visible so the
    /// first call can present it, matching the location and reminder tools.
    var isAvailableForAdvertisement: Bool { isAuthorized() }

    // MARK: - Init

    init(
        provider: any RemindersProviding = AppleRemindersProvider(),
        calendar: Calendar = .current,
        isAuthorized: @escaping @MainActor @Sendable () -> Bool = { Self.isRemindersAvailable }
    ) {
        self.provider = provider
        self.calendar = calendar
        self.isAuthorized = isAuthorized
    }

    // MARK: - Execute

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let list = try Self.validatedList(from: arguments)
        try await ensureAuthorization()
        try Task.checkCancellation()
        let reminders = try await provider.incompleteReminders(list: list)
        let visible = Array(reminders.prefix(Self.maximumReminders))
        return ToolExecutionResult(
            text: Self.resultText(
                for: visible, hiddenCount: reminders.count - visible.count, list: list, calendar: calendar
            ),
            isEphemeral: true
        )
    }

    // MARK: - Helpers

    /// Advertised whenever EventKit can serve reminders: denied or restricted access hides the
    /// tool, while an undecided prompt stays visible so the first call can present it.
    static var isRemindersAvailable: Bool {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .notDetermined:
            return true
        case .denied, .restricted, .writeOnly:
            return false
        @unknown default:
            return false
        }
    }

    @MainActor
    private func ensureAuthorization() async throws {
        var status = await provider.authorizationStatus()
        if status == .undecided {
            // The system presents its prompt once; later requests only return the stored decision.
            status = await provider.requestAuthorization() ? .granted : .denied
        }
        guard status == .granted else { throw GetRemindersToolError.notAuthorized }
    }

    static func validatedList(from arguments: String) throws -> String? {
        let trimmedArguments = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedArguments.isEmpty else { return nil }
        guard let data = trimmedArguments.data(using: .utf8),
              let arguments = try? JSONDecoder().decode(Arguments.self, from: data) else {
            throw GetRemindersToolError.invalidArguments
        }
        guard let list = arguments.list?.trimmingCharacters(in: .whitespacesAndNewlines), !list.isEmpty else {
            return nil
        }
        return singleLine(list)
    }

    static func resultText(
        for reminders: [ReminderSnapshot], hiddenCount: Int, list: String?, calendar: Calendar
    ) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = calendar
        dateFormatter.timeZone = calendar.timeZone
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .short
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = calendar.timeZone
        dayFormatter.dateStyle = .medium
        dayFormatter.timeStyle = .none

        var text: String
        if reminders.isEmpty {
            text = list.map { String(localized: "No incomplete reminders in \"\($0)\".") }
                ?? String(localized: "No incomplete reminders.")
        } else {
            text = list.map { String(localized: "Incomplete reminders in \"\($0)\" (\(reminders.count)):") }
                ?? String(localized: "Incomplete reminders (\(reminders.count)):")
        }
        for (index, reminder) in reminders.enumerated() {
            text += "\n\(index + 1). \(singleLine(reminder.title))"
            if !reminder.listName.isEmpty {
                text += " (\(String(localized: "List")): \(singleLine(reminder.listName)))"
            }
            if let dueDateComponents = reminder.dueDateComponents,
               let dueDate = calendar.date(from: dueDateComponents) {
                let hasTime = dueDateComponents.hour != nil || dueDateComponents.minute != nil
                let due = hasTime ? dateFormatter.string(from: dueDate) : dayFormatter.string(from: dueDate)
                text += ", \(String(localized: "due")) \(due)"
            }
            if let notes = reminder.notes, !notes.isEmpty {
                let display = singleLine(notes)
                let bounded = display.count > maximumNotesLength
                    ? String(display.prefix(maximumNotesLength)) + "…"
                    : display
                text += ". \(String(localized: "Notes")): \(bounded)"
            }
        }
        if hiddenCount > 0 {
            text += "\n… \(String(localized: "and \(hiddenCount) more"))"
        }
        return text
    }

    /// Strips control characters and folds line breaks into single spaces. Reminder fields are user data that a
    /// shared list lets other people write, so one reminder must stay on one numbered line and cannot forge others.
    static func singleLine(_ value: String) -> String {
        UserQuestion.displayText(value)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

// MARK: - Arguments

private struct Arguments: Decodable {
    let list: String?
}

// MARK: - AppleRemindersProvider

struct AppleRemindersProvider: RemindersProviding {
    // MARK: - RemindersProviding

    func authorizationStatus() async -> ReminderAuthorization {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return .granted
        case .denied, .restricted, .writeOnly:
            // Write-only access cannot read reminders, so it is treated like a denial, matching advertisement.
            return .denied
        case .notDetermined:
            return .undecided
        @unknown default:
            return .undecided
        }
    }

    func requestAuthorization() async -> Bool {
        let store = EKEventStore()
        return (try? await store.requestFullAccessToReminders()) ?? false
    }

    func incompleteReminders(list: String?) async throws -> [ReminderSnapshot] {
        let store = EKEventStore()
        let calendars = store.calendars(for: .reminder)
        var selectedCalendars = calendars
        if let list {
            let matches = calendars.filter { $0.title.localizedCaseInsensitiveCompare(list) == .orderedSame }
            guard !matches.isEmpty else {
                throw GetRemindersToolError.listNotFound(available: calendars.map(\.title))
            }
            selectedCalendars = matches
        }
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: selectedCalendars
        )
        let snapshots: [ReminderSnapshot] = try await withCheckedThrowingContinuation { continuation in
            // EventKit runs this completion on its own queue, so nothing in it may be main-actor isolated.
            store.fetchReminders(matching: predicate) { @Sendable fetched in
                continuation.resume(returning: (fetched ?? []).map(Self.snapshot))
            }
        }
        return snapshots
    }

    nonisolated static func snapshot(of reminder: EKReminder) -> ReminderSnapshot {
        ReminderSnapshot(
            title: reminder.title,
            listName: reminder.calendar?.title ?? "",
            dueDateComponents: reminder.dueDateComponents,
            notes: reminder.notes
        )
    }
}

// MARK: - GetRemindersToolError

nonisolated enum GetRemindersToolError: LocalizedError, Equatable {
    case invalidArguments
    case notAuthorized
    case listNotFound(available: [String])

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            String(localized: "get_reminders needs a JSON object with an optional list string.")
        case .notAuthorized:
            String(localized: """
                Reminders permission was not granted. \
                Tell the user to allow Reminders for Jackfield in system settings.
                """)
        case .listNotFound(let available):
            if available.isEmpty {
                String(localized: "The user has no reminder lists.")
            } else {
                String(localized: """
                    No reminder list matches. Tell the user, and retry without a list filter if needed. \
                    Available lists: \(available.joined(separator: ", ")).
                    """)
            }
        }
    }
}
