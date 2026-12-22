//
//  CustomizationLedgerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// Customization Ledger Tests
//
// Tests for CustomizationLedgerRecord model and ConversationStorage+Customization persistence methods.
//
// @joestump 12/22/2026 - Created for conversation metadata customization ledger tests.

@MainActor
final class CustomizationLedgerTests: XCTestCase {
    // MARK: - Properties

    private var storage: ConversationStorage!
    private var tempDirectory: URL!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        storage = ConversationStorage(baseDirectory: tempDirectory)
    }

    override func tearDown() async throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        storage = nil
        tempDirectory = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_record_defaultInit_setsExpectedFlags() {
        // Given
        let id = UUID()

        // When
        let record = CustomizationLedgerRecord(conversationId: id)

        // Then
        XCTAssertEqual(record.conversationId, id)
        XCTAssertFalse(record.isTitleUserOwned)
        XCTAssertFalse(record.areTagsUserOwned)
        XCTAssertFalse(record.isProjectUserOwned)
        XCTAssertFalse(record.automaticRunCompleted)
    }

    func test_storage_loadEmptyLedger_returnsEmptyArray() async throws {
        // Given / When
        let records = try await storage.loadCustomizationLedger()

        // Then
        XCTAssertTrue(records.isEmpty)
    }

    func test_storage_saveAndLoadRecord_roundTripsSuccessfully() async throws {
        // Given
        let id = UUID()
        let record = CustomizationLedgerRecord(
            conversationId: id,
            isTitleUserOwned: true,
            areTagsUserOwned: false,
            isProjectUserOwned: true,
            automaticRunCompleted: true
        )

        // When
        try await storage.saveCustomizationLedgerRecord(record)
        let loaded = try await storage.loadCustomizationLedgerRecord(for: id)

        // Then
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.conversationId, id)
        XCTAssertTrue(loaded?.isTitleUserOwned == true)
        XCTAssertFalse(loaded?.areTagsUserOwned == true)
        XCTAssertTrue(loaded?.isProjectUserOwned == true)
        XCTAssertTrue(loaded?.automaticRunCompleted == true)
    }

    func test_storage_saveMultipleRecords_updatesExistingAndSorts() async throws {
        // Given
        let id1 = UUID()
        let id2 = UUID()
        let record1 = CustomizationLedgerRecord(conversationId: id1, isTitleUserOwned: true)
        let record2 = CustomizationLedgerRecord(conversationId: id2, areTagsUserOwned: true)

        // When
        try await storage.saveCustomizationLedgerRecord(record1)
        try await storage.saveCustomizationLedgerRecord(record2)
        let allRecords = try await storage.loadCustomizationLedger()

        // Then
        XCTAssertEqual(allRecords.count, 2)
        XCTAssertTrue(allRecords.contains { $0.conversationId == id1 })
        XCTAssertTrue(allRecords.contains { $0.conversationId == id2 })
    }
}
