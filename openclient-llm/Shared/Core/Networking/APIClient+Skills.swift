//
//  APIClient+Skills.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - LiteLLM Skills

extension APIClient {
    func listSkills(limit: Int?, afterId: String?, beforeId: String?) async throws -> SkillsListResponse {
        LogManager.network("→ GET /v1/skills")
        var queryItems = [
            URLQueryItem(name: "beta", value: "true"),
            URLQueryItem(name: "custom_llm_provider", value: "litellm_proxy")
        ]
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        if let afterId {
            queryItems.append(URLQueryItem(name: "after_id", value: afterId))
        }
        if let beforeId {
            queryItems.append(URLQueryItem(name: "before_id", value: beforeId))
        }
        let response: SkillsListResponse = try await request(
            endpoint: "v1/skills",
            method: .get,
            body: nil,
            queryItems: queryItems
        )
        LogManager.success("listSkills returned \(response.data.count) skills")
        return response
    }

    func createSkill(displayTitle: String?, file: MultipartFileData) async throws -> SkillInfo {
        LogManager.network("→ MULTIPART POST /v1/skills file=\(file.fileName)")
        var fields = ["custom_llm_provider": "litellm_proxy"]
        if let displayTitle, !displayTitle.isEmpty {
            fields["display_title"] = displayTitle
        }
        let skill: SkillInfo = try await multipartRequest(
            endpoint: "v1/skills",
            fields: fields,
            files: [file],
            queryItems: [URLQueryItem(name: "beta", value: "true")],
            timeoutInterval: 125
        )
        LogManager.success("createSkill id=\(skill.id)")
        return skill
    }

    func deleteSkill(skillId: String) async throws -> DeleteSkillResponse {
        LogManager.network("→ DELETE /v1/skills/\(skillId)")
        let response: DeleteSkillResponse = try await request(
            endpoint: "v1/skills/\(skillId)",
            method: .delete,
            body: nil,
            queryItems: [URLQueryItem(name: "beta", value: "true")]
        )
        LogManager.success("deleteSkill id=\(response.id)")
        return response
    }
}

// MARK: - LiteLLM Skill Hub

extension APIClient {
    func listSkillHubSkills(
        query: String?,
        tag: String?,
        securityScanPassed: Bool?,
        sortBy: SkillHubSortField?,
        sortOrder: SkillHubSortOrder?,
        offset: Int?,
        limit: Int?
    ) async throws -> SkillHubListResponse {
        LogManager.network("→ GET /skill-hub/skills")
        var queryItems = [URLQueryItem]()
        if let query, !query.isEmpty {
            queryItems.append(URLQueryItem(name: "query", value: query))
        }
        if let tag, !tag.isEmpty {
            queryItems.append(URLQueryItem(name: "tag", value: tag))
        }
        if let securityScanPassed {
            queryItems.append(URLQueryItem(
                name: "security_scan_passed",
                value: securityScanPassed ? "true" : "false"
            ))
        }
        if let sortBy {
            queryItems.append(URLQueryItem(name: "sort_by", value: sortBy.rawValue))
        }
        if let sortOrder {
            queryItems.append(URLQueryItem(name: "sort_order", value: sortOrder.rawValue))
        }
        if let offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(offset)))
        }
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        let response: SkillHubListResponse = try await request(
            endpoint: "skill-hub/skills",
            method: .get,
            body: nil,
            queryItems: queryItems.isEmpty ? nil : queryItems
        )
        LogManager.success("listSkillHubSkills returned \(response.skills.count) skills")
        return response
    }

    func getSkillHubSkill(name: String) async throws -> SkillHubSkill {
        LogManager.network("→ GET /skill-hub/skills/\(name)")
        let skill: SkillHubSkill = try await request(
            endpoint: "skill-hub/skills/\(name)",
            method: .get,
            body: nil
        )
        LogManager.success("getSkillHubSkill name=\(skill.name)")
        return skill
    }

    func getSkillHubSkillContent(name: String) async throws -> String {
        let endpoint = "skill-hub/skills/\(name)/content"
        LogManager.network("→ GET /\(endpoint)")
        let prepared = try buildRequest(endpoint: endpoint, method: .get, body: nil)
        let (data, response) = try await performRequest(prepared)
        try validateResponse(response)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        LogManager.network("← GET /\(endpoint) [\(statusCode)] \(data.count) bytes")
        guard let content = String(data: data, encoding: .utf8) else {
            throw APIError.decodingError
        }
        return content
    }
}
