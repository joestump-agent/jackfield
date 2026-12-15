//
//  ScheduledTask.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - ScheduledTaskSchedule

nonisolated enum ScheduledTaskSchedule: Equatable, Sendable, Codable {
    case oneShot(fireAt: Date)
    case cron(expression: String)

    var summary: String {
        switch self {
        case .oneShot(let fireAt): "one-shot at \(CronToolFormatting.dateText(fireAt))"
        case .cron(let expression): "cron '\(expression)'"
        }
    }
}

// MARK: - ScheduledTask

nonisolated struct ScheduledTask: Identifiable, Equatable, Sendable, Codable {
    let id: UUID
    var prompt: String
    var conversationID: UUID?
    var schedule: ScheduledTaskSchedule
    var createdAt: Date
    var lastRunDate: Date?

    init(
        id: UUID = UUID(),
        prompt: String,
        conversationID: UUID? = nil,
        schedule: ScheduledTaskSchedule,
        createdAt: Date = Date(),
        lastRunDate: Date? = nil
    ) {
        self.id = id
        self.prompt = prompt
        self.conversationID = conversationID
        self.schedule = schedule
        self.createdAt = createdAt
        self.lastRunDate = lastRunDate
    }

    /// The next deadline, or nil when the task will not fire again. A deadline that has already
    /// passed is reported as `now`, so the task is due.
    ///
    /// A recurring task's deadline is the first cron slot after its last run (or its creation).
    /// When the app was not running for several slots that deadline is long past, so the task
    /// fires once now; recording that run moves the deadline to the next slot after it, so the
    /// task resumes on its grid and missed occurrences are never replayed one by one.
    func nextRunDate(at now: Date, calendar: Calendar = .current) -> Date? {
        let fire: Date
        switch schedule {
        case .oneShot(let fireAt):
            guard lastRunDate == nil else { return nil }
            fire = fireAt
        case .cron(let expression):
            guard let cron = try? CronExpression(expression),
                  let next = cron.nextFireDate(after: lastRunDate ?? createdAt, calendar: calendar) else { return nil }
            fire = next
        }
        return fire <= now ? now : fire
    }

    /// Whether the task should run at `now`: its deadline has arrived and it will fire.
    func isDue(at now: Date, calendar: Calendar = .current) -> Bool {
        guard let next = nextRunDate(at: now, calendar: calendar) else { return false }
        return next <= now
    }
}

// MARK: - CronExpression

enum CronExpressionError: LocalizedError {
    case wrongFieldCount(Int)
    case invalidField(String)

    var errorDescription: String? {
        switch self {
        case .wrongFieldCount(let count):
            String(localized: "expected 5 fields (minute hour day-of-month month day-of-week), found \(count)")
        case .invalidField(let field):
            String(localized: "unsupported value '\(field)'")
        }
    }
}

/// Five-field cron expression: minute, hour, day-of-month, month, day-of-week (0 or 7 is Sunday).
/// Supports `*`, values, ranges, lists, and steps.
nonisolated struct CronExpression: Sendable {
    nonisolated static let maximumSearchInterval: TimeInterval = 5 * 366 * 24 * 60 * 60

    let expression: String
    private let minutes: Set<Int>
    private let hours: Set<Int>
    private let daysOfMonth: Set<Int>
    private let months: Set<Int>
    private let daysOfWeek: Set<Int>
    private let isDayOfMonthRestricted: Bool
    private let isDayOfWeekRestricted: Bool

    init(_ expression: String) throws {
        let fields = expression.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count == 5 else { throw CronExpressionError.wrongFieldCount(fields.count) }
        minutes = try Self.values(for: fields[0], minimum: 0, maximum: 59)
        hours = try Self.values(for: fields[1], minimum: 0, maximum: 23)
        daysOfMonth = try Self.values(for: fields[2], minimum: 1, maximum: 31)
        months = try Self.values(for: fields[3], minimum: 1, maximum: 12)
        daysOfWeek = Set(try Self.values(for: fields[4], minimum: 0, maximum: 7).map { $0 % 7 })
        // As in Vixie cron, a day field that starts with `*` (including `*/n`) is unrestricted.
        isDayOfMonthRestricted = !fields[2].hasPrefix("*")
        isDayOfWeekRestricted = !fields[4].hasPrefix("*")
        self.expression = fields.joined(separator: " ")
    }

    /// The first fire time strictly after `date`, on whole minutes in the calendar's time zone.
    ///
    /// The search skips whole months, days, and hours that cannot match, so even a yearly or
    /// never-firing expression costs a few hundred steps rather than one per minute. The
    /// scheduler evaluates it on the main actor on every tick.
    func nextFireDate(after date: Date, calendar: Calendar = .current) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        components.second = 0
        guard let start = calendar.date(from: components),
              var candidate = calendar.date(byAdding: .minute, value: 1, to: start) else { return nil }
        let limit = date.addingTimeInterval(Self.maximumSearchInterval)
        while candidate <= limit {
            let parts = calendar.dateComponents([.minute, .hour, .day, .month, .weekday], from: candidate)
            guard let minute = parts.minute, let hour = parts.hour, let day = parts.day,
                  let month = parts.month, let weekday = parts.weekday else { return nil }
            let next: Date?
            if !months.contains(month) {
                next = calendar.dateInterval(of: .month, for: candidate)?.end
            } else if !matchesDay(day: day, weekday: weekday) {
                next = calendar.dateInterval(of: .day, for: candidate)?.end
            } else if !hours.contains(hour) {
                next = calendar.dateInterval(of: .hour, for: candidate)?.end
            } else if !minutes.contains(minute) || isRepeatedWallClockTime(candidate, calendar: calendar) {
                next = calendar.date(byAdding: .minute, value: 1, to: candidate)
            } else {
                return candidate
            }
            guard let next, next > candidate else { return nil }
            candidate = next
        }
        return nil
    }

    /// True for the second pass through an hour that daylight saving time repeats. The slot
    /// already fired on the first pass, so, as in cron, it does not fire again.
    private func isRepeatedWallClockTime(_ date: Date, calendar: Calendar) -> Bool {
        let wallClock = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute], from: date)
        guard let firstOccurrence = calendar.date(from: wallClock) else { return false }
        return firstOccurrence < date
    }

    private func matchesDay(day: Int, weekday: Int) -> Bool {
        switch (isDayOfMonthRestricted, isDayOfWeekRestricted) {
        case (false, false): true
        case (true, false): daysOfMonth.contains(day)
        case (false, true): daysOfWeek.contains(weekday - 1)
        case (true, true): daysOfMonth.contains(day) || daysOfWeek.contains(weekday - 1)
        }
    }

    /// A field number written as ASCII digits only. `Int("+5")` would also accept a sign.
    private static func number(_ text: Substring) -> Int? {
        text.allSatisfy { $0.isASCII && $0.isNumber } ? Int(text) : nil
    }

    private static func values(for field: String, minimum: Int, maximum: Int) throws -> Set<Int> {
        var result: Set<Int> = []
        for part in field.split(separator: ",", omittingEmptySubsequences: false) {
            result.formUnion(try values(forItem: part, minimum: minimum, maximum: maximum))
        }
        guard !result.isEmpty else { throw CronExpressionError.invalidField(field) }
        return result
    }

    /// One comma-separated item: `*`, a value, or a range, each with an optional `/step`.
    private static func values(forItem part: Substring, minimum: Int, maximum: Int) throws -> StrideThrough<Int> {
        let stepParts = part.split(separator: "/", omittingEmptySubsequences: false)
        guard stepParts.count <= 2, stepParts.allSatisfy({ !$0.isEmpty }) else {
            throw CronExpressionError.invalidField(String(part))
        }
        var step = 1
        if stepParts.count == 2 {
            guard let parsed = number(stepParts[1]), parsed > 0 else {
                throw CronExpressionError.invalidField(String(part))
            }
            step = parsed
        }
        let range = stepParts[0]
        if range == "*" {
            return stride(from: minimum, through: maximum, by: step)
        }
        // Every bound must be plain digits: "-5", "+5", "1-x", and "1-2-3" are rejected.
        let rawBounds = range.split(separator: "-", omittingEmptySubsequences: false)
        let bounds = rawBounds.compactMap(number)
        guard bounds.count == rawBounds.count else { throw CronExpressionError.invalidField(String(part)) }
        let lower: Int
        let upper: Int
        switch bounds.count {
        case 1: lower = bounds[0]; upper = stepParts.count == 2 ? maximum : bounds[0]
        case 2: lower = bounds[0]; upper = bounds[1]
        default: throw CronExpressionError.invalidField(String(part))
        }
        guard lower <= upper, lower >= minimum, upper <= maximum else {
            throw CronExpressionError.invalidField(String(part))
        }
        return stride(from: lower, through: upper, by: step)
    }
}
