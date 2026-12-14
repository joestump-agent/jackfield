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
/// filters on `isEnabled`. Other clients may write a partial sidecar, so every field is optional
/// on the wire and missing dates fall back to the row's own timestamps.
nonisolated struct MemoryCloudMetadata: Codable, Equatable, Sendable {
    var schema: Int
    var isEnabled: Bool
    var source: MemoryItem.Source
    var createdAt: Date?
    var updatedAt: Date?

    init(
        schema: Int = 1,
        isEnabled: Bool,
        source: MemoryItem.Source,
        createdAt: Date?,
        updatedAt: Date?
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
        createdAt = Self.decodeDate(container, forKey: .createdAt)
        updatedAt = Self.decodeDate(container, forKey: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(createdAt.map(Self.iso8601.string(from:)), forKey: .createdAt)
        try container.encodeIfPresent(updatedAt.map(Self.iso8601.string(from:)), forKey: .updatedAt)
    }

    private static var iso8601: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    private static func decodeDate(
        _ container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> Date? {
        guard let string = try? container.decode(String.self, forKey: key) else { return nil }
        if let date = iso8601.date(from: string) { return date }
        let fallback = ISO8601DateFormatter()
        fallback.formatOptions = [.withInternetDateTime]
        return fallback.date(from: string)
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

    private enum CodingKeys: String, CodingKey {
        case memoryId, key, value, metadata, userId, teamId, createdAt, createdBy, updatedAt, updatedBy
    }
}

nonisolated extension LiteLLMMemoryEntry {
    /// LiteLLM accepts any JSON as `metadata` and an unfiltered list returns every client's rows,
    /// so a sidecar in another shape decodes as absent instead of failing the whole response.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        memoryId = try container.decodeIfPresent(String.self, forKey: .memoryId)
        key = try container.decode(String.self, forKey: .key)
        value = try container.decode(String.self, forKey: .value)
        metadata = try? container.decodeIfPresent(MemoryCloudMetadata.self, forKey: .metadata)
        userId = try container.decodeIfPresent(String.self, forKey: .userId)
        teamId = try container.decodeIfPresent(String.self, forKey: .teamId)
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        createdBy = try container.decodeIfPresent(String.self, forKey: .createdBy)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        updatedBy = try container.decodeIfPresent(String.self, forKey: .updatedBy)
    }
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
    /// The LiteLLM user who deleted the memory.
    var userId: String?
}

// MARK: - User

/// The part of `GET /v2/user/info` that identifies the user behind a key.
nonisolated struct LiteLLMUser: Decodable, Equatable, Sendable {
    let userId: String
    let userAlias: String?
    let userEmail: String?

    /// LiteLLM has no username field, and the ID of a single sign-on user is often a random string.
    var displayName: String {
        [userAlias, userEmail].compactMap(\.self).first { !$0.isEmpty } ?? userId
    }
}

// MARK: - Write request

/// Body for `POST /v1/memory` (create) and `PUT /v1/memory/{key}` (upsert). `user_id` and
/// `team_id` are left to the calling virtual key's identity, which LiteLLM stamps on create.
nonisolated struct LiteLLMMemoryWriteRequest: Encodable, Sendable {
    let key: String
    let value: String
    let metadata: MemoryCloudMetadata?
}
