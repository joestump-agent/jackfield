//
//  APIClient+Memory.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - LiteLLM Memory Cloud

extension APIClient {
    func listMemoryEntries(keyPrefix: String, page: Int, pageSize: Int) async throws -> LiteLLMMemoryListResponse {
        LogManager.network("→ GET /v1/memory prefix=\(keyPrefix) page=\(page)")
        let response: LiteLLMMemoryListResponse = try await request(
            endpoint: "v1/memory",
            method: .get,
            body: nil,
            queryItems: [
                URLQueryItem(name: "key_prefix", value: keyPrefix),
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "page_size", value: String(pageSize)),
            ]
        )
        LogManager.success("listMemoryEntries returned \(response.memories.count) entries")
        return response
    }

    func getMemoryEntry(key: String) async throws -> LiteLLMMemoryEntry {
        let response: LiteLLMMemoryEntry = try await request(
            endpoint: "v1/memory/\(key)",
            method: .get,
            body: nil
        )
        return response
    }

    func createMemoryEntry(payload: LiteLLMMemoryWriteRequest) async throws -> LiteLLMMemoryEntry {
        let response: LiteLLMMemoryEntry = try await request(
            endpoint: "v1/memory",
            method: .post,
            body: payload
        )
        return response
    }

    func upsertMemoryEntry(key: String, payload: LiteLLMMemoryWriteRequest) async throws -> LiteLLMMemoryEntry {
        let response: LiteLLMMemoryEntry = try await request(
            endpoint: "v1/memory/\(key)",
            method: .put,
            body: payload
        )
        return response
    }

    func deleteMemoryEntry(key: String) async throws -> LiteLLMMemoryDeleteResponse {
        let response: LiteLLMMemoryDeleteResponse = try await request(
            endpoint: "v1/memory/\(key)",
            method: .delete,
            body: nil
        )
        return response
    }
}
