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
    func listSkillHubSkills(_ query: SkillHubQuery) async throws -> SkillHubListResponse {
        LogManager.network("→ GET /skill-hub/skills")
        var queryItems = [URLQueryItem]()
        if let queryText = query.query, !queryText.isEmpty {
            queryItems.append(URLQueryItem(name: "query", value: queryText))
        }
        if let tag = query.tag, !tag.isEmpty {
            queryItems.append(URLQueryItem(name: "tag", value: tag))
        }
        if let securityScanPassed = query.securityScanPassed {
            queryItems.append(URLQueryItem(
                name: "security_scan_passed",
                value: securityScanPassed ? "true" : "false"
            ))
        }
        if let sortBy = query.sortBy {
            queryItems.append(URLQueryItem(name: "sort_by", value: sortBy.rawValue))
        }
        if let sortOrder = query.sortOrder {
            queryItems.append(URLQueryItem(name: "sort_order", value: sortOrder.rawValue))
        }
        if let offset = query.offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(offset)))
        }
        if let limit = query.limit {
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

    func getSkillHubSkillArchive(name: String) async throws -> Data {
        let endpoint = "skill-hub/skills/\(name)/archive"
        LogManager.network("→ GET /\(endpoint)")
        let prepared = try buildRequest(endpoint: endpoint, method: .get, body: nil, timeoutInterval: 120)
        let (data, response) = try await performRequest(prepared)
        try validateResponse(response)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        LogManager.network("← GET /\(endpoint) [\(statusCode)] \(data.count) bytes")
        guard data.count <= SkillArchive.maximumBytes else {
            throw APIError.invalidResponse
        }
        return data
    }

    func uploadSkillHubSkill(file: MultipartFileData) async throws -> SkillHubPublishResult {
        LogManager.network("→ MULTIPART POST /skill-hub/skills/upload file=\(file.fileName)")
        let result: SkillHubPublishResult = try await multipartRequest(
            endpoint: "skill-hub/skills/upload",
            fields: [:],
            files: [file],
            queryItems: nil,
            timeoutInterval: 125
        )
        LogManager.success("uploadSkillHubSkill \(result.logDescription)")
        return result
    }
}
