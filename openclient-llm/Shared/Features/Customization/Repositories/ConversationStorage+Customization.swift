//
//  ConversationStorage+Customization.swift
//  openclient-llm
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization Ledger Storage Extension
//
// Local-only persistence operations on ConversationStorage for the customization ledger.
// Reads and writes CustomizationLedgerRecord items directly to local JSON storage without
// joining cloud sync snapshots or export/backup documents.
//
// @joestump 12/22/2026 - Added customization ledger persistence methods to ConversationStorage.

extension ConversationStorage {
    func loadCustomizationLedger() throws -> [CustomizationLedgerRecord] {
        try ensureDirectoryExists()
        return try readCustomizationLedger()
    }

    func readCustomizationLedger() throws -> [CustomizationLedgerRecord] {
        let url = documentsURL.appendingPathComponent(CustomizationLedgerRecord.fileName)
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let records = try makeDecoder().decode([CustomizationLedgerRecord].self, from: Data(contentsOf: url))
        guard Set(records.map(\.conversationId)).count == records.count else {
            throw CloudSyncError.invalidConversationData
        }
        return sortCustomizationLedger(records)
    }

    func writeCustomizationLedger(_ records: [CustomizationLedgerRecord]) throws {
        let url = documentsURL.appendingPathComponent(CustomizationLedgerRecord.fileName)
        let sorted = sortCustomizationLedger(records)
        guard !sorted.isEmpty else {
            try removeLocalFileIfPresent(url)
            return
        }
        let data = try makeEncoder().encode(sorted)
        try writeIfChanged(data, to: url)
        guard try Data(contentsOf: url) == data else { throw CloudSyncError.invalidConversationData }
    }

    func sortCustomizationLedger(_ records: [CustomizationLedgerRecord]) -> [CustomizationLedgerRecord] {
        records.sorted { $0.conversationId.uuidString < $1.conversationId.uuidString }
    }

    func saveCustomizationLedgerRecord(_ record: CustomizationLedgerRecord) throws {
        try Task.checkCancellation()
        try ensureDirectoryExists()
        var records = try readCustomizationLedger()
        records.removeAll { $0.conversationId == record.conversationId }
        records.append(record)
        try writeCustomizationLedger(records)
    }

    func loadCustomizationLedgerRecord(for conversationId: UUID) throws -> CustomizationLedgerRecord? {
        let records = try readCustomizationLedger()
        return records.first { $0.conversationId == conversationId }
    }
}
