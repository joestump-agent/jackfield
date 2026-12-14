//
//  SetReminderToolTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import os
import XCTest
@testable import openclient_llm

@MainActor
final class SetReminderToolTests: XCTestCase {
    // MARK: - Properties

    nonisolated private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return calendar
    }

    // MARK: - Tests — definition and metadata

    func test_definition_isFunctionRequiringBodyWithDelayOrDateTime() {
        // Given
        let sut = makeTool(MockReminderScheduler())

        // When
        let definition = sut.definition

        // Then
        XCTAssertEqual(definition.type, "function")
        XCTAssertEqual(definition.function.name, "set_reminder")
        XCTAssertEqual(Set(definition.function.parameters.properties.keys),
                       ["delay_seconds", "fire_at", "title", "body"])
        XCTAssertEqual(definition.function.parameters.required, ["body"])
    }

    func test_builtInToolMetadata_defaultsToEnabledAndAlwaysAllow() {
        // Given / When / Then
        XCTAssertEqual(BuiltInTool(rawValue: "set_reminder"), .setReminder)
        XCTAssertEqual(BuiltInTool.setReminder.defaultPermission, .alwaysAllow)
        XCTAssertTrue(BuiltInTool.setReminder.isDefaultEnabled)
        XCTAssertEqual(BuiltInTool.setReminder.permissionStorageKey, "builtIn.set_reminder")
        XCTAssertFalse(BuiltInTool.setReminder.refreshesContextEstimate)
        XCTAssertFalse(BuiltInTool.setReminder.isImageGenerationTool)
    }

    func test_builtInToolMetadata_providesDisplaySymbolStatusAndGuidance() {
        // Given / When / Then
        XCTAssertFalse(BuiltInTool.setReminder.displayName.isEmpty)
        XCTAssertTrue(BuiltInTool.setReminder.description.contains("notification"))
        XCTAssertFalse(BuiltInTool.setReminder.symbolName.isEmpty)
        XCTAssertEqual(
            BuiltInTool.setReminder.runningStatus(modelName: nil),
            String(localized: "Setting a reminder...")
        )
        XCTAssertTrue(BuiltInTool.setReminder.agentGuidance.contains("`set_reminder`"))
        XCTAssertTrue(BuiltInTool.setReminder.deviceGuidance.contains("set_reminder"))
    }

    func test_isAvailableForAdvertisement_reflectsInjectedPermissionState() {
        // Given / When / Then
        XCTAssertTrue(makeTool(MockReminderScheduler(), isAuthorized: { true }).isAvailableForAdvertisement)
        XCTAssertFalse(makeTool(MockReminderScheduler(), isAuthorized: { false }).isAvailableForAdvertisement)
    }

    func test_refreshAuthorization_storesSystemStatusForAdvertising() async {
        // Given
        let scheduler = MockReminderScheduler()
        scheduler.authorization = .denied
        ReminderAuthorizationCache.update(.granted)

        // When
        await SetReminderTool.refreshAuthorization(scheduler: scheduler)

        // Then
        XCTAssertEqual(ReminderAuthorizationCache.latest, .denied)
        ReminderAuthorizationCache.update(.undecided)
    }

    // MARK: - Tests — execute

    func test_execute_withDelay_schedulesRelativeToInjectedClock() async throws {
        // Given
        let scheduler = MockReminderScheduler()
        let sut = makeTool(scheduler)

        // When
        let result = try await sut.execute(arguments: #"{"delay_seconds": 600, "body": "Stretch"}"#)

        // Then
        XCTAssertFalse(result.isEphemeral)
        let scheduled = try XCTUnwrap(scheduler.scheduled.first)
        XCTAssertEqual(scheduled.fireDate, Self.now.addingTimeInterval(600))
        XCTAssertEqual(scheduled.content, ReminderContent(title: String(localized: "Reminder"), body: "Stretch"))
        XCTAssertTrue(result.text.contains(String(localized: "Reminder")))
        XCTAssertTrue(result.text.contains("America/Los_Angeles"))
        XCTAssertTrue(result.text.contains("reminder-1"))
    }

    func test_execute_withLocalDateTime_usesDeviceTimeZone() async throws {
        // Given
        let scheduler = MockReminderScheduler()
        let sut = makeTool(scheduler)

        // When
        _ = try await sut.execute(arguments: #"{"fire_at": "2027-01-15T09:30", "body": "Call"}"#)

        // Then
        let fireDate = try XCTUnwrap(scheduler.scheduled.first?.fireDate)
        XCTAssertEqual(fireDate.timeIntervalSince1970, 1_800_000_000 + 9.5 * 3_600, accuracy: 1)
    }

    func test_execute_withOffsetDateTime_honoursTheOffset() async throws {
        // Given
        let scheduler = MockReminderScheduler()
        let sut = makeTool(scheduler)

        // When
        _ = try await sut.execute(arguments: #"{"fire_at": "2027-01-15T09:30:00Z", "body": "Call"}"#)

        // Then
        let fireDate = try XCTUnwrap(scheduler.scheduled.first?.fireDate)
        XCTAssertEqual(fireDate.timeIntervalSince1970, 1_800_000_000 + 1.5 * 3_600, accuracy: 1)
    }

    func test_execute_withSkippedDaylightSavingTime_movesForward() throws {
        // Given
        let components = DateComponents(year: 2027, month: 3, day: 14, hour: 2, minute: 30)
        let start = try XCTUnwrap(calendar.date(from: components))
        let now = start.addingTimeInterval(-3_600)

        // When
        let reminder = try SetReminderTool.validatedReminder(
            from: #"{"fire_at": "2027-03-14T02:30", "body": "Call"}"#, now: now, calendar: calendar
        )

        // Then
        XCTAssertEqual(calendar.component(.hour, from: reminder.fireDate), 3)
    }

    func test_execute_whenUndecided_requestsAuthorizationThenSchedules() async throws {
        // Given
        let scheduler = MockReminderScheduler()
        scheduler.authorization = .undecided
        let sut = makeTool(scheduler)

        // When
        _ = try await sut.execute(arguments: #"{"delay_seconds": 60, "body": "Stretch"}"#)

        // Then
        XCTAssertEqual(scheduler.requestAuthorizationCallCount, 1)
        XCTAssertEqual(scheduler.scheduled.count, 1)
        XCTAssertEqual(ReminderAuthorizationCache.latest, .granted)
        ReminderAuthorizationCache.update(.undecided)
    }

    // MARK: - Tests — execute rejections

    func test_execute_withDeniedPermission_returnsErrorWithoutSchedulingOrPrompting() async {
        // Given
        let scheduler = MockReminderScheduler()
        scheduler.authorization = .denied
        let sut = makeTool(scheduler)

        // When / Then
        await assertThrows(.notAuthorized) {
            _ = try await sut.execute(arguments: #"{"delay_seconds": 60, "body": "Stretch"}"#)
        }
        XCTAssertEqual(scheduler.requestAuthorizationCallCount, 0)
        XCTAssertTrue(scheduler.scheduled.isEmpty)
    }

    func test_execute_withDeclinedPrompt_returnsErrorWithoutScheduling() async {
        // Given
        let scheduler = MockReminderScheduler()
        scheduler.authorization = .undecided
        scheduler.requestAuthorizationResult = false
        let sut = makeTool(scheduler)

        // When / Then
        await assertThrows(.notAuthorized) {
            _ = try await sut.execute(arguments: #"{"delay_seconds": 60, "body": "Stretch"}"#)
        }
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        XCTAssertEqual(ReminderAuthorizationCache.latest, .denied)
        ReminderAuthorizationCache.update(.undecided)
    }

    func test_execute_withFullPendingLimit_returnsErrorWithoutScheduling() async {
        // Given
        let scheduler = MockReminderScheduler()
        scheduler.pendingCount = SetReminderTool.maximumPendingNotifications
        let sut = makeTool(scheduler)

        // When / Then
        await assertThrows(.pendingLimitExceeded(limit: SetReminderTool.maximumPendingNotifications)) {
            _ = try await sut.execute(arguments: #"{"delay_seconds": 60, "body": "Stretch"}"#)
        }
        XCTAssertTrue(scheduler.scheduled.isEmpty)
        XCTAssertTrue(SetReminderToolError.pendingLimitExceeded(limit: 64).errorDescription?.contains("64") == true)
    }

    func test_execute_belowPendingLimit_schedules() async throws {
        // Given
        let scheduler = MockReminderScheduler()
        scheduler.pendingCount = SetReminderTool.maximumPendingNotifications - 1
        let sut = makeTool(scheduler)

        // When
        _ = try await sut.execute(arguments: #"{"delay_seconds": 60, "body": "Stretch"}"#)

        // Then
        XCTAssertEqual(scheduler.scheduled.count, 1)
    }

    func test_execute_withMalformedArguments_returnsInvalidArguments() async {
        // Given
        let sut = makeTool(MockReminderScheduler())

        // When / Then
        await assertThrows(.invalidArguments) { _ = try await sut.execute(arguments: "not json") }
        await assertThrows(.invalidArguments) { _ = try await sut.execute(arguments: #"{"delay_seconds": "soon"}"#) }
    }

    func test_execute_withMissingOrAmbiguousTime_returnsError() async {
        // Given
        let sut = makeTool(MockReminderScheduler())

        // When / Then
        await assertThrows(.missingTime) { _ = try await sut.execute(arguments: #"{"body": "Stretch"}"#) }
        await assertThrows(.ambiguousTime) {
            _ = try await sut.execute(
                arguments: #"{"delay_seconds": 60, "fire_at": "2027-01-15T09:30", "body": "Stretch"}"#
            )
        }
    }

    func test_execute_withNonPositiveOrAbsurdDelay_returnsError() async {
        // Given
        let sut = makeTool(MockReminderScheduler())
        let maximumDelay = Int(SetReminderTool.maximumDelaySeconds)

        // When / Then
        await assertThrows(.invalidDelay) {
            _ = try await sut.execute(arguments: #"{"delay_seconds": 0, "body": "x"}"#)
        }
        await assertThrows(.invalidDelay) {
            _ = try await sut.execute(arguments: #"{"delay_seconds": -5, "body": "x"}"#)
        }
        await assertThrows(.timeTooFar) {
            _ = try await sut.execute(arguments: "{\"delay_seconds\": \(maximumDelay + 1), \"body\": \"x\"}")
        }
    }

    func test_execute_withPastFarOrInvalidDateTime_returnsError() async {
        // Given
        let scheduler = MockReminderScheduler()
        let sut = makeTool(scheduler)
        let tooFar = "2028-03-01T09:30"

        // When / Then
        await assertThrows(.timeInPast) {
            _ = try await sut.execute(arguments: #"{"fire_at": "2026-01-01T09:30", "body": "x"}"#)
        }
        await assertThrows(.timeTooFar) {
            _ = try await sut.execute(arguments: "{\"fire_at\": \"\(tooFar)\", \"body\": \"x\"}")
        }
        await assertThrows(.invalidDateTime) {
            _ = try await sut.execute(arguments: #"{"fire_at": "tomorrow", "body": "x"}"#)
        }
        await assertThrows(.invalidDateTime) {
            _ = try await sut.execute(arguments: #"{"fire_at": "2027-01-15", "body": "x"}"#)
        }
        XCTAssertTrue(scheduler.scheduled.isEmpty)
    }

    func test_execute_whenTimePassesDuringAuthorization_returnsError() async {
        // Given
        let scheduler = MockReminderScheduler()
        scheduler.authorization = .undecided
        let clock = OSAllocatedUnfairLock(initialState: Self.now)
        let sut = SetReminderTool(
            scheduler: scheduler, now: { clock.withLock { $0 } }, calendar: calendar, isAuthorized: { true }
        )
        scheduler.onRequestAuthorization = { clock.withLock { $0 = Self.now.addingTimeInterval(3_600) } }

        // When / Then
        await assertThrows(.timeInPast) {
            _ = try await sut.execute(arguments: #"{"fire_at": "2027-01-15T00:30", "body": "Stretch"}"#)
        }
        XCTAssertTrue(scheduler.scheduled.isEmpty)
    }

    func test_execute_withMissingOrControlOnlyBody_returnsError() async {
        // Given
        let sut = makeTool(MockReminderScheduler())

        // When / Then
        await assertThrows(.missingBody) { _ = try await sut.execute(arguments: #"{"delay_seconds": 60}"#) }
        await assertThrows(.missingBody) { _ = try await sut.execute(arguments: #"{"delay_seconds": 60, "body": ""}"#) }
        await assertThrows(.missingBody) {
            _ = try await sut.execute(arguments: "{\"delay_seconds\": 60, \"body\": \"\\u0003\\u0007\"}")
        }
    }

    func test_execute_withOverLongTitleOrBody_returnsError() async {
        // Given
        let scheduler = MockReminderScheduler()
        let sut = makeTool(scheduler)
        let longTitle = String(repeating: "a", count: SetReminderTool.maximumTitleLength + 1)
        let longBody = String(repeating: "b", count: SetReminderTool.maximumBodyLength + 1)

        // When / Then
        await assertThrows(.titleTooLong) {
            _ = try await sut.execute(
                arguments: "{\"delay_seconds\": 60, \"title\": \"\(longTitle)\", \"body\": \"x\"}"
            )
        }
        await assertThrows(.bodyTooLong) {
            _ = try await sut.execute(arguments: "{\"delay_seconds\": 60, \"body\": \"\(longBody)\"}")
        }
        XCTAssertTrue(scheduler.scheduled.isEmpty)
    }

    func test_execute_withBlankTitleOrControlCharacters_usesDefaultAndStripsControls() async throws {
        // Given
        let scheduler = MockReminderScheduler()
        let sut = makeTool(scheduler)

        // When
        _ = try await sut.execute(
            arguments: "{\"delay_seconds\": 60, \"title\": \"  \", \"body\": \"Call\\u0007 now\"}"
        )

        // Then
        XCTAssertEqual(scheduler.scheduled.first?.content, ReminderContent(
            title: String(localized: "Reminder"), body: "Call now"
        ))
    }

    func test_execute_whenSchedulingFails_propagatesError() async {
        // Given
        struct Failure: Error {}
        let scheduler = MockReminderScheduler()
        scheduler.schedulingError = Failure()
        let sut = makeTool(scheduler)

        // When / Then
        do {
            _ = try await sut.execute(arguments: #"{"delay_seconds": 60, "body": "Stretch"}"#)
            XCTFail("Expected the scheduler error to propagate")
        } catch {
            XCTAssertTrue(error is Failure)
        }
    }

    // MARK: - Tests — registry and settings

    func test_registry_advertisesSetReminderWhenEnabledAndNotDenied() {
        // Given
        let tool = makeTool(MockReminderScheduler(), isAuthorized: { true })
        let sut = ToolRegistry(tools: [ConfiguredBuiltInTool(tool: tool, settingsManager: MockSettingsManager())])

        // When / Then
        XCTAssertTrue(sut.definitions.contains { $0.function.name == "set_reminder" })
    }

    func test_registry_hidesSetReminderWhenDeniedDisabledOrDisallowed() {
        // Given
        let permissionSettings = MockSettingsManager()
        permissionSettings.setBuiltInToolPermission(.deny, for: .setReminder)
        let deniedPermission = ConfiguredBuiltInTool(
            tool: makeTool(MockReminderScheduler(), isAuthorized: { true }), settingsManager: permissionSettings
        )
        let deniedBySystem = ConfiguredBuiltInTool(
            tool: makeTool(MockReminderScheduler(), isAuthorized: { false }), settingsManager: MockSettingsManager()
        )
        let enablementSettings = MockSettingsManager()
        enablementSettings.setIsBuiltInToolEnabled(false, for: .setReminder)
        let disabled = ConfiguredBuiltInTool(
            tool: makeTool(MockReminderScheduler(), isAuthorized: { true }), settingsManager: enablementSettings
        )

        // When / Then
        for tool in [deniedPermission, deniedBySystem, disabled] {
            XCTAssertFalse(ToolRegistry(tools: [tool]).definitions.contains { $0.function.name == "set_reminder" })
        }
    }

    func test_default_includesSetReminderTool() {
        // Given
        let sut = ToolRegistry.default(
            locationTool: GetLocationTool(isAuthorized: { true }),
            reminderTool: makeTool(MockReminderScheduler(), isAuthorized: { true })
        )

        // When / Then
        XCTAssertTrue(sut.definitions.map(\.function.name).contains("set_reminder"))
    }

    // MARK: - Helpers

    private func makeTool(
        _ scheduler: MockReminderScheduler,
        isAuthorized: @escaping @MainActor @Sendable () -> Bool = { true }
    ) -> SetReminderTool {
        SetReminderTool(scheduler: scheduler, now: { Self.now }, calendar: calendar, isAuthorized: isAuthorized)
    }

    private func assertThrows(
        _ expected: SetReminderToolError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ action: () async throws -> Void
    ) async {
        do {
            try await action()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? SetReminderToolError, expected, file: file, line: line)
        }
    }
}
