//
//  SetReminderTool.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import UserNotifications

// MARK: - ReminderAuthorization

enum ReminderAuthorization: Equatable, Sendable {
    case granted
    case denied
    case undecided
}

// MARK: - ReminderAuthorizationCache

/// The notification authorization status last read from the system.
///
/// `isAvailableForAdvertisement` is synchronous, so the tool reads this MainActor-isolated snapshot.
/// It is refreshed when a chat loads, when built-in tool settings change, and whenever the tool or the
/// Tools screen reads or requests authorization.
@MainActor
enum ReminderAuthorizationCache {
    private(set) static var latest: ReminderAuthorization = .undecided

    static func update(_ status: ReminderAuthorization) {
        latest = status
    }
}

// MARK: - ReminderContent

struct ReminderContent: Equatable, Sendable {
    let title: String
    let body: String
}

// MARK: - ReminderScheduling

protocol ReminderScheduling: Sendable {
    func authorizationStatus() async -> ReminderAuthorization
    func requestAuthorization() async -> Bool
    func pendingNotificationCount() async -> Int
    /// Schedules one local notification and returns its identifier.
    func schedule(_ content: ReminderContent, fireDate: Date) async throws -> String
}

// MARK: - SetReminderTool

struct SetReminderTool: ChatToolProtocol {
    // MARK: - Properties

    nonisolated static let name = "set_reminder"

    /// iOS, iPadOS, and macOS keep at most 64 pending local notifications per app.
    nonisolated static let maximumPendingNotifications = 64
    nonisolated static let maximumTitleLength = 64
    nonisolated static let maximumBodyLength = 180
    nonisolated static let maximumDelaySeconds: TimeInterval = 365 * 24 * 60 * 60

    private let scheduler: any ReminderScheduling
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let isAuthorized: @MainActor @Sendable () -> Bool

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: Self.name,
                description: "Schedules a local notification on the user's device so they are reminded later. " +
                    "Use it when the user asks to be reminded about something. " +
                    "Pass exactly one of delay_seconds (preferred) or fire_at, plus a short body.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "delay_seconds": ToolParameterProperty(
                            type: "integer",
                            description: "Seconds from now until the reminder fires. 1 to 31536000 (365 days). " +
                                "Preferred over fire_at."
                        ),
                        "fire_at": ToolParameterProperty(
                            type: "string",
                            description: "Absolute time as ISO 8601 'YYYY-MM-DDTHH:mm' or 'YYYY-MM-DDTHH:mm:ss', " +
                                "interpreted in the device's current time zone. Must be in the future and " +
                                "within 365 days; call get_current_datetime first to learn the device's date and time."
                        ),
                        "title": ToolParameterProperty(
                            type: "string",
                            description: "Short title of the notification. At most 64 characters. " +
                                "Defaults to 'Reminder'."
                        ),
                        "body": ToolParameterProperty(
                            type: "string",
                            description: "What to remind the user about, in the user's language. " +
                                "At most 180 characters."
                        )
                    ],
                    required: ["body"]
                )
            )
        )
    }

    /// Advertised until the user denies notification access. An undecided prompt stays visible so the
    /// first call can present it, matching the location tool.
    var isAvailableForAdvertisement: Bool { isAuthorized() }

    // MARK: - Init

    init(
        scheduler: any ReminderScheduling = AppleReminderScheduler(),
        now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current,
        isAuthorized: @escaping @MainActor @Sendable () -> Bool = {
            ReminderAuthorizationCache.latest != .denied
        }
    ) {
        self.scheduler = scheduler
        self.now = now
        self.calendar = calendar
        self.isAuthorized = isAuthorized
    }

    // MARK: - Execute

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        let reminder = try Self.validatedReminder(from: arguments, now: now(), calendar: calendar)
        try await ensureAuthorization()
        try Task.checkCancellation()
        // Authorization may have waited for the user, so the fire date is rechecked against the clock.
        guard reminder.fireDate > now() else { throw SetReminderToolError.timeInPast }
        let pendingCount = await scheduler.pendingNotificationCount()
        guard pendingCount < Self.maximumPendingNotifications else {
            throw SetReminderToolError.pendingLimitExceeded(limit: Self.maximumPendingNotifications)
        }
        try Task.checkCancellation()
        let identifier = try await scheduler.schedule(reminder.content, fireDate: reminder.fireDate)
        return ToolExecutionResult(text: Self.resultText(
            for: reminder.content, fireDate: reminder.fireDate, identifier: identifier, calendar: calendar
        ))
    }

    /// Reads the system authorization status into the cache used for advertising.
    @MainActor
    static func refreshAuthorization(scheduler: any ReminderScheduling = AppleReminderScheduler()) async {
        let status = await scheduler.authorizationStatus()
        ReminderAuthorizationCache.update(status)
    }

    // MARK: - Helpers

    @MainActor
    private func ensureAuthorization() async throws {
        var status = await scheduler.authorizationStatus()
        if status == .undecided {
            // The system presents its prompt once; later requests only return the stored decision.
            status = await scheduler.requestAuthorization() ? .granted : .denied
        }
        ReminderAuthorizationCache.update(status)
        guard status == .granted else { throw SetReminderToolError.notAuthorized }
    }

    struct ValidatedReminder: Equatable {
        let content: ReminderContent
        let fireDate: Date
    }

    static func validatedReminder(from arguments: String, now: Date, calendar: Calendar) throws -> ValidatedReminder {
        guard let data = arguments.data(using: .utf8),
              let arguments = try? JSONDecoder().decode(Arguments.self, from: data) else {
            throw SetReminderToolError.invalidArguments
        }
        let title = try validatedTitle(arguments.title)
        let body = try validatedBody(arguments.body)
        let fireDate = try validatedFireDate(delaySeconds: arguments.delaySeconds, fireAt: arguments.fireAt,
                                             now: now, calendar: calendar)
        return ValidatedReminder(content: ReminderContent(title: title, body: body), fireDate: fireDate)
    }

    private static func validatedTitle(_ title: String?) throws -> String {
        guard let title else { return String(localized: "Reminder") }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= maximumTitleLength else { throw SetReminderToolError.titleTooLong }
        let display = UserQuestion.displayText(trimmed)
        return display.isEmpty ? String(localized: "Reminder") : display
    }

    private static func validatedBody(_ body: String?) throws -> String {
        guard let body, !body.isEmpty else { throw SetReminderToolError.missingBody }
        guard body.count <= maximumBodyLength else { throw SetReminderToolError.bodyTooLong }
        let display = UserQuestion.displayText(body)
        guard !display.isEmpty else { throw SetReminderToolError.missingBody }
        return display
    }

    private static func validatedFireDate(
        delaySeconds: Int?, fireAt: String?, now: Date, calendar: Calendar
    ) throws -> Date {
        switch (delaySeconds, fireAt) {
        case (nil, nil):
            throw SetReminderToolError.missingTime
        case (.some, .some):
            throw SetReminderToolError.ambiguousTime
        case (.some(let delay), nil):
            guard delay > 0 else { throw SetReminderToolError.invalidDelay }
            guard TimeInterval(delay) <= maximumDelaySeconds else { throw SetReminderToolError.timeTooFar }
            return now.addingTimeInterval(TimeInterval(delay))
        case (nil, .some(let value)):
            guard let fireDate = Self.fireDate(from: value, calendar: calendar) else {
                throw SetReminderToolError.invalidDateTime
            }
            guard fireDate > now else { throw SetReminderToolError.timeInPast }
            guard fireDate.timeIntervalSince(now) <= maximumDelaySeconds else { throw SetReminderToolError.timeTooFar }
            return fireDate
        }
    }

    /// Resolves an absolute time deterministically: a string with a UTC offset or `Z` is that instant;
    /// a string without one is a wall-clock time in the device's current time zone, resolved by the
    /// device calendar (a skipped daylight-saving time moves forward, an ambiguous one takes the first).
    static func fireDate(from value: String, calendar: Calendar) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let instant = try? Date(trimmed, strategy: .iso8601) {
            return instant
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }

    static func resultText(
        for content: ReminderContent, fireDate: Date, identifier: String, calendar: Calendar
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return String(localized: """
            Reminder "\(content.title)" scheduled for \(formatter.string(from: fireDate)) \
            (\(calendar.timeZone.identifier)). Identifier: \(identifier)
            """)
    }
}

// MARK: - Arguments

private struct Arguments: Decodable {
    let delaySeconds: Int?
    let fireAt: String?
    let title: String?
    let body: String?

    enum CodingKeys: String, CodingKey {
        case title, body
        case delaySeconds = "delay_seconds"
        case fireAt = "fire_at"
    }
}

// MARK: - AppleReminderScheduler

struct AppleReminderScheduler: ReminderScheduling {
    // MARK: - ReminderScheduling

    func authorizationStatus() async -> ReminderAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .granted
        case .denied:
            return .denied
        case .notDetermined:
            return .undecided
        @unknown default:
            return .undecided
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func pendingNotificationCount() async -> Int {
        await UNUserNotificationCenter.current().pendingNotificationRequests().count
    }

    func schedule(_ content: ReminderContent, fireDate: Date) async throws -> String {
        let notificationContent = UNMutableNotificationContent()
        notificationContent.title = content.title
        notificationContent.body = content.body
        notificationContent.sound = .default
        let identifier = "reminder-\(UUID().uuidString)"
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: fireDate
            ),
            repeats: false
        )
        try await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: identifier, content: notificationContent, trigger: trigger)
        )
        return identifier
    }
}

// MARK: - SetReminderToolError

nonisolated enum SetReminderToolError: LocalizedError, Equatable {
    case invalidArguments
    case missingTime
    case ambiguousTime
    case invalidDelay
    case invalidDateTime
    case timeInPast
    case timeTooFar
    case missingBody
    case bodyTooLong
    case titleTooLong
    case notAuthorized
    case pendingLimitExceeded(limit: Int)

    var errorDescription: String? {
        switch self {
        case .invalidArguments:
            String(localized: "set_reminder needs a JSON object with a body string and a delay_seconds or fire_at.")
        case .missingTime:
            String(localized: "set_reminder needs either delay_seconds or fire_at.")
        case .ambiguousTime:
            String(localized: "set_reminder accepts only one of delay_seconds or fire_at, not both.")
        case .invalidDelay:
            String(localized: "delay_seconds must be a whole number of at least 1.")
        case .invalidDateTime:
            String(localized: """
                fire_at must be an ISO 8601 date and time such as 2026-01-31T09:30, in the device's time zone.
                """)
        case .timeInPast:
            String(localized: "The reminder time is in the past. Give a future time or a delay_seconds delay.")
        case .timeTooFar:
            String(localized: "Reminders can be scheduled at most 365 days ahead.")
        case .missingBody:
            String(localized: "set_reminder needs a nonblank body.")
        case .bodyTooLong:
            String(localized: "The body is too long. Keep it under \(SetReminderTool.maximumBodyLength) characters.")
        case .titleTooLong:
            String(localized: "The title is too long. Keep it under \(SetReminderTool.maximumTitleLength) characters.")
        case .notAuthorized:
            String(localized: """
                Reminder permission was not granted. \
                Tell the user to allow notifications for Jackfield in system settings.
                """)
        case .pendingLimitExceeded(let limit):
            String(localized: """
                The device already holds \(limit) pending notifications, the most it keeps, so the reminder was not \
                scheduled. Tell the user that earlier reminders or notifications must fire or be cleared first.
                """)
        }
    }
}
