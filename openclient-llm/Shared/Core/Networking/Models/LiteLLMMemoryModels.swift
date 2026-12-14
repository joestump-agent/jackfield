//
//  LiteLLMMemoryModels.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Memory cloud metadata

/// Sidecar metadata stored on each mirrored LiteLLM memory entry. LiteLLM keeps `value` as
/// opaque text and has no enable flag or source concept, so those ride here and injection
/// filters on `isEnabled`.
nonisolated struct MemoryCloudMetadata: Codable, Equatable, Sendable {
    var schema: Int
    var isEnabled: Bool
    var source: MemoryItem.Source
    var createdAt: Date
    var updatedAt: Date

    init(
        schema: Int = 1,
        isEnabled: Bool,
        source: MemoryItem.Source,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.schema = schema
        self.isEnabled = isEnabled
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case schema
        case isEnabled = "enabled"
        case source
        case createdAt
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schema = (try? container.decode(Int.self, forKey: .schema)) ?? 1
        isEnabled = (try? container.decode(Bool.self, forKey: .isEnabled)) ?? true
        source = (try? container.decode(MemoryItem.Source.self, forKey: .source)) ?? .user
        createdAt = try Self.decodeDate(container, forKey: .createdAt)
        updatedAt = try Self.decodeDate(container, forKey: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(source, forKey: .source)
        try container.encode(Self.iso8601.string(from: createdAt), forKey: .createdAt)
        try container.encode(Self.iso8601.string(from: updatedAt), forKey: .updatedAt)
    }

    private static var iso8601: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    private static func decodeDate(
        _ container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> Date {
        if let string = try? container.decode(String.self, forKey: key) {
            if let date = iso8601.date(from: string) { return date }
            let fallback = ISO8601DateFormatter()
            fallback.formatOptions = [.withInternetDateTime]
            if let date = fallback.date(from: string) { return date }
        }
        return try container.decode(Date.self, forKey: key)
    }
}

// MARK: - LiteLLM memory entry

/// One row returned by the LiteLLM `/v1/memory` endpoints. `memoryId` is LiteLLM's own entry
/// UUID; the mirrored `MemoryItem.id` travels in the key suffix instead.
nonisolated struct LiteLLMMemoryEntry: Codable, Equatable, Sendable {
    let memoryId: String?
    let key: String
    let value: String
    let metadata: MemoryCloudMetadata?
    let userId: String?
    let teamId: String?
    let createdAt: String?
    let createdBy: String?
    let updatedAt: String?
    let updatedBy: String?
}

// MARK: - List response

nonisolated struct LiteLLMMemoryListResponse: Decodable, Sendable {
    let memories: [LiteLLMMemoryEntry]
    let total: Int?
}

// MARK: - Delete response

nonisolated struct LiteLLMMemoryDeleteResponse: Decodable, Sendable {
    let key: String
    let deleted: Bool
}

// MARK: - Deletion tombstone

/// A delete recorded in the namespace so devices that sync later converge the same delete.
nonisolated struct MemoryCloudTombstone: Equatable, Sendable {
    let id: UUID
    let deletedAt: Date
}

// MARK: - Write request

/// Body for `POST /v1/memory` (create) and `PUT /v1/memory/{key}` (upsert). `user_id` and
/// `team_id` are left to the calling virtual key's identity, which LiteLLM stamps on create.
nonisolated struct LiteLLMMemoryWriteRequest: Encodable, Sendable {
    let key: String
    let value: String
    let metadata: MemoryCloudMetadata?
}
