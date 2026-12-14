//
//  MemoryCloudSyncManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol MemoryCloudSyncManagerProtocol: Sendable {
    /// Probes `GET /v1/memory`; a `404` means the proxy predates the memory API.
    func probeAvailability() async throws -> Bool
    /// Pulls every entry under the namespace prefix, paginating at the API's maximum page size.
    func fetchAllEntries(namespace: String) async throws -> [LiteLLMMemoryEntry]
    /// Creates the entry, falling back to upsert when the globally-unique key already exists (409).
    func pushItem(_ item: MemoryItem, namespace: String) async throws
    /// Upserts the entry under the namespace prefix.
    func upsertItem(_ item: MemoryItem, namespace: String) async throws
    /// Deletes the entry; a `404` is treated as already deleted so deletes stay idempotent.
    func deleteItem(id: UUID, namespace: String) async throws
    /// Writes the deletion tombstone carrying the delete time so other devices converge the delete.
    func writeTombstone(id: UUID, deletedAt: Date, namespace: String) async throws
    /// Parses deletion tombstones out of fetched entries.
    func tombstones(from entries: [LiteLLMMemoryEntry], namespace: String) -> [MemoryCloudTombstone]
    /// The list filter that selects one namespace's entries.
    func keyPrefix(namespace: String) -> String
    /// Maps a remote entry back to a local item using the key suffix as the item id.
    func memoryItem(for entry: LiteLLMMemoryEntry, keyPrefix: String) -> MemoryItem?
    /// Builds the metadata sidecar carried on each mirrored entry.
    func metadata(for item: MemoryItem) -> MemoryCloudMetadata
}

/// The key reaches LiteLLM but may not call `/v1/memory`. Settings pairs it with the route to allow.
nonisolated struct MemoryCloudAccessError: LocalizedError, Equatable, Sendable {
    static let requiredRoute = "/v1/memory"

    var errorDescription: String? {
        String(localized: "This LiteLLM key is not allowed to use the memory API.")
    }
}

/// Mirrors local `MemoryItem`s into the LiteLLM proxy's server-side memory store under a
/// per-install namespace. The local `MemoryManager` stays the source of truth; this manager
/// owns the remote lane: availability probing, prefix pagination, the `openclient:{namespace}:`
/// key scheme, and the create/update/delete deltas.
struct MemoryCloudSyncManager: MemoryCloudSyncManagerProtocol {
    // MARK: - Properties

    private let settingsManager: SettingsManagerProtocol
    private let client: APIClientProtocol?

    /// Fallback namespace so an unset namespace still produces well-formed, stable keys.
    static let defaultNamespace = "default"
    private static let pageSize = 500

    // MARK: - Init

    init(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        client: APIClientProtocol? = nil
    ) {
        self.settingsManager = settingsManager
        self.client = client
    }

    // MARK: - Public

    func probeAvailability() async throws -> Bool {
        let client = resolveClient()
        do {
            let response: LiteLLMMemoryListResponse = try await client.request(
                endpoint: "v1/memory",
                method: .get,
                body: nil,
                timeoutInterval: 30
            )
            _ = response
            return true
        } catch let error as APIError {
            if case .httpError(let statusCode) = error, statusCode == 404 { return false }
            throw readError(error)
        }
    }

    func fetchAllEntries(namespace: String) async throws -> [LiteLLMMemoryEntry] {
        let prefix = keyPrefix(namespace: namespace)
        var collected: [LiteLLMMemoryEntry] = []
        var page = 1
        while true {
            let response: LiteLLMMemoryListResponse
            do {
                response = try await resolveClient().listMemoryEntries(
                    keyPrefix: prefix,
                    page: page,
                    pageSize: Self.pageSize
                )
            } catch let error as APIError {
                throw readError(error)
            }
            collected.append(contentsOf: response.memories)
            if response.memories.count < Self.pageSize { break }
            if let total = response.total, collected.count >= total { break }
            page += 1
            if page > 10_000 { break }
        }
        return collected
    }

    func pushItem(_ item: MemoryItem, namespace: String) async throws {
        let client = resolveClient()
        let key = remoteKey(id: item.id, namespace: namespace)
        let payload = writePayload(for: item, key: key)
        do {
            _ = try await client.createMemoryEntry(payload: payload)
        } catch let error as APIError {
            guard case .httpError(let statusCode) = error, statusCode == 409 else { throw writeError(error) }
            try await upsertItem(item, namespace: namespace)
        }
    }

    func upsertItem(_ item: MemoryItem, namespace: String) async throws {
        let client = resolveClient()
        let key = remoteKey(id: item.id, namespace: namespace)
        let payload = writePayload(for: item, key: key)
        do {
            _ = try await client.upsertMemoryEntry(key: key, payload: payload)
        } catch let error as APIError {
            throw writeError(error)
        }
    }

    func deleteItem(id: UUID, namespace: String) async throws {
        let client = resolveClient()
        let key = remoteKey(id: id, namespace: namespace)
        do {
            _ = try await client.deleteMemoryEntry(key: key)
        } catch let error as APIError {
            if case .httpError(let statusCode) = error, statusCode == 404 { return }
            throw writeError(error)
        }
    }

    func writeTombstone(id: UUID, deletedAt: Date, namespace: String) async throws {
        let client = resolveClient()
        let key = tombstoneKey(id: id, namespace: namespace)
        let payload = LiteLLMMemoryWriteRequest(
            key: key,
            value: Self.tombstoneDateFormatter.string(from: deletedAt),
            metadata: nil
        )
        do {
            _ = try await client.upsertMemoryEntry(key: key, payload: payload)
        } catch let error as APIError {
            throw writeError(error)
        }
    }

    func tombstones(from entries: [LiteLLMMemoryEntry], namespace: String) -> [MemoryCloudTombstone] {
        let segment = tombstoneKeyPrefix(namespace: namespace)
        return entries.compactMap { entry in
            guard entry.key.hasPrefix(segment) else { return nil }
            let idString = String(entry.key.dropFirst(segment.count))
            guard let id = UUID(uuidString: idString),
                  let deletedAt = parseDate(entry.value) ?? parseDate(entry.updatedAt) else { return nil }
            return MemoryCloudTombstone(id: id, deletedAt: deletedAt)
        }
    }

    func keyPrefix(namespace: String) -> String {
        "openclient:\(resolvedNamespace(namespace)):"
    }

    func memoryItem(for entry: LiteLLMMemoryEntry, keyPrefix: String) -> MemoryItem? {
        guard entry.key.hasPrefix(keyPrefix) else { return nil }
        let idString = String(entry.key.dropFirst(keyPrefix.count))
        guard let id = UUID(uuidString: idString) else { return nil }
        let createdAt = entry.metadata?.createdAt ?? parseDate(entry.createdAt) ?? Date()
        let updatedAt = entry.metadata?.updatedAt ?? parseDate(entry.updatedAt) ?? createdAt
        return MemoryItem(
            id: id,
            content: entry.value,
            isEnabled: entry.metadata?.isEnabled ?? true,
            createdAt: createdAt,
            source: entry.metadata?.source ?? .user,
            updatedAt: updatedAt
        )
    }

    func metadata(for item: MemoryItem) -> MemoryCloudMetadata {
        MemoryCloudMetadata(
            isEnabled: item.isEnabled,
            source: item.source,
            createdAt: item.createdAt,
            updatedAt: item.updatedAt
        )
    }

    // MARK: - Private

    private func resolveClient() -> APIClientProtocol {
        client ?? APIClient(
            serverBaseURL: settingsManager.getServerBaseURL(),
            apiKey: settingsManager.getAPIKey(),
            customHeaders: settingsManager.getCustomHeaders()
        )
    }

    private func resolvedNamespace(_ namespace: String) -> String {
        let trimmed = namespace.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultNamespace : trimmed
    }

    private func remoteKey(id: UUID, namespace: String) -> String {
        "openclient:\(resolvedNamespace(namespace)):\(id.uuidString)"
    }

    private func tombstoneKeyPrefix(namespace: String) -> String {
        "openclient:\(resolvedNamespace(namespace)):deleted:"
    }

    private func tombstoneKey(id: UUID, namespace: String) -> String {
        "openclient:\(resolvedNamespace(namespace)):deleted:\(id.uuidString)"
    }

    private static var tombstoneDateFormatter: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    private func writePayload(for item: MemoryItem, key: String) -> LiteLLMMemoryWriteRequest {
        LiteLLMMemoryWriteRequest(key: key, value: item.content, metadata: metadata(for: item))
    }

    private func parseDate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        let fallback = ISO8601DateFormatter()
        fallback.formatOptions = [.withInternetDateTime]
        return fallback.date(from: value)
    }

    /// LiteLLM leaves `/v1/memory` out of its built-in route groups, so a key limited to LLM API routes
    /// is refused with `403` and an unrestricted key of a regular user with `401`. Both are fixed by
    /// allowing the route, while the generic `401` text would blame a key that works for chat.
    private func readError(_ error: APIError) -> Error {
        switch error {
        case .unauthorized, .httpError(statusCode: 403):
            MemoryCloudAccessError()
        default:
            error
        }
    }

    /// LiteLLM rejects writes from a key without an identity with `400`, and writes to a row the key
    /// can read but does not own, such as a teammate's, with `403`.
    private func writeError(_ error: APIError) -> APIError {
        guard case .httpError(let statusCode) = error else { return error }
        switch statusCode {
        case 400:
            return .invalidRequest(String(localized: """
                This LiteLLM key has no user or team bound to it, so memory entries cannot be stored. \
                Bind a user_id or team_id to the key, then try again.
                """))
        case 403:
            return .invalidRequest(String(localized: """
                This LiteLLM key is not allowed to change a memory in this namespace. \
                Shared memories can be changed only by their owner or a team admin.
                """))
        default:
            return error
        }
    }
}
