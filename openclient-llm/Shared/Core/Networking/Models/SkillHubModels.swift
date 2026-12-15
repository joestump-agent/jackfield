//
//  SkillHubModels.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Skill Hub author

/// LiteLLM `PluginAuthor`: `{name, email}`.
nonisolated struct SkillHubAuthor: Codable, Equatable, Hashable, Sendable {
    let name: String
    let email: String?
}

// MARK: - Skill Hub import source

/// LiteLLM `SkillImportSource`: the remote Git or skills.sh source a skill was imported from.
nonisolated struct SkillHubImportSource: Codable, Equatable, Hashable, Sendable {
    let url: String
    let ref: String?
    let path: String?
    let skill: String?
    let gitHost: String?
}

// MARK: - Skill Hub skill

/// One entry of the LiteLLM Skill Hub catalog (`GET /skill-hub/skills`).
nonisolated struct SkillHubSkill: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let description: String?
    let version: String?
    let updatedAt: String?
    let createdAt: String?
    let createdBy: String?
    let approvedBy: String?
    let publishedBy: String?
    let securityScanPassed: Bool
    let visibility: String?
    let source: [String: String]
    let importSource: SkillHubImportSource?
    let downloadUrl: String?
    let contentUrl: String?
    let domain: String?
    let namespace: String?
    let keywords: [String]?
    let author: SkillHubAuthor?
    let category: String?
    let homepage: String?
    /// Reported by the list endpoint only; LiteLLM leaves it null on `GET /skill-hub/skills/{name}`.
    var downloadCount: Int?

    init(
        id: String,
        name: String,
        description: String? = nil,
        version: String? = nil,
        updatedAt: String? = nil,
        createdAt: String? = nil,
        createdBy: String? = nil,
        approvedBy: String? = nil,
        publishedBy: String? = nil,
        securityScanPassed: Bool = false,
        visibility: String? = nil,
        source: [String: String] = [:],
        importSource: SkillHubImportSource? = nil,
        downloadUrl: String? = nil,
        contentUrl: String? = nil,
        domain: String? = nil,
        namespace: String? = nil,
        keywords: [String]? = nil,
        author: SkillHubAuthor? = nil,
        category: String? = nil,
        homepage: String? = nil,
        downloadCount: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.version = version
        self.updatedAt = updatedAt
        self.createdAt = createdAt
        self.createdBy = createdBy
        self.approvedBy = approvedBy
        self.publishedBy = publishedBy
        self.securityScanPassed = securityScanPassed
        self.visibility = visibility
        self.source = source
        self.importSource = importSource
        self.downloadUrl = downloadUrl
        self.contentUrl = contentUrl
        self.domain = domain
        self.namespace = namespace
        self.keywords = keywords
        self.author = author
        self.category = category
        self.homepage = homepage
        self.downloadCount = downloadCount
    }

    var displayName: String {
        MCPDisplayText.sanitize(name, fallback: id, maximumLength: 160)
    }

    var displayDescription: String? {
        description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : description
    }

    /// The homepage as a web link. Publishers choose this value, so other schemes are not opened.
    var homepageURL: URL? {
        guard let homepage, let url = URL(string: homepage),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// LiteLLM sets `download_url` only on entries that hold a skill's files. The others point at a repository
    /// or plugin, which the server cannot hand over as one skill.
    var hasStoredArchive: Bool {
        downloadUrl?.isEmpty == false
    }

    /// The repository or address a pointer entry refers to, for display.
    var sourceReference: String? {
        guard !hasStoredArchive else { return nil }
        let location = [source["repo"], source["url"]].compactMap(\.self).first { !$0.isEmpty }
        guard let location else { return nil }
        guard let path = source["path"], !path.isEmpty else { return location }
        return "\(location) (\(path))"
    }

    /// The repository a pointer entry refers to, as an address the repository import screen can start from.
    var sourceRepositoryAddress: String? {
        guard !hasStoredArchive else { return nil }
        return [source["url"], source["repo"]].compactMap(\.self).first { !$0.isEmpty }
    }

    /// Drops the leading YAML block of a SKILL.md, which is metadata rather than readable content.
    static func removingFrontMatter(from markdown: String) -> String {
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let isDelimiter = { (line: Substring) in line.trimmingCharacters(in: .whitespaces) == "---" }
        guard let first = lines.first, isDelimiter(first),
              let end = lines.dropFirst().firstIndex(where: isDelimiter) else { return markdown }
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
    }
}

// MARK: - Skill Hub publish result

/// LiteLLM `SkillHubMutationResponse`: the published skill, or a submission that waits for an admin's review.
nonisolated enum SkillHubPublishResult: Decodable, Equatable, Sendable {
    case published(SkillHubSkill)
    case pendingReview(submissionId: String)

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decodeIfPresent(String.self, forKey: .status) == "pending_review" {
            self = .pendingReview(submissionId: try container.decode(String.self, forKey: .submissionId))
        } else {
            self = .published(try SkillHubSkill(from: decoder))
        }
    }

    var logDescription: String {
        switch self {
        case .published(let skill): "published name=\(skill.name)"
        case .pendingReview(let submissionId): "pending review submission=\(submissionId)"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case status
        case submissionId
    }
}

// MARK: - Skill Hub list response

/// LiteLLM `SkillHubList`: `{skills, count, next_offset, tags}`.
nonisolated struct SkillHubListResponse: Decodable, Equatable, Sendable {
    let skills: [SkillHubSkill]
    let count: Int
    let nextOffset: Int?
    let tags: [String]

    init(skills: [SkillHubSkill], count: Int = 0, nextOffset: Int? = nil, tags: [String] = []) {
        self.skills = skills
        self.count = count
        self.nextOffset = nextOffset
        self.tags = tags
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        skills = try container.decode([SkillHubSkill].self, forKey: .skills)
        count = (try? container.decode(Int.self, forKey: .count)) ?? skills.count
        nextOffset = try container.decodeIfPresent(Int.self, forKey: .nextOffset)
        tags = (try? container.decode([String].self, forKey: .tags)) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case skills
        case count
        case nextOffset
        case tags
    }
}

// MARK: - Skill Hub sort options

/// LiteLLM `SkillSortField` values accepted by `GET /skill-hub/skills`.
nonisolated enum SkillHubSortField: String, CaseIterable, Codable, Equatable, Sendable {
    case name
    case downloadCount = "download_count"
    case updatedAt = "updated_at"
    case createdAt = "created_at"
    case createdBy = "created_by"
    case publishedBy = "published_by"
    case approvedBy = "approved_by"
    case securityScanPassed = "security_scan_passed"
}

/// LiteLLM `sort_order` values accepted by `GET /skill-hub/skills`.
nonisolated enum SkillHubSortOrder: String, CaseIterable, Codable, Equatable, Sendable {
    case asc
    case desc
}

// MARK: - Skill Hub query

/// Filter bundle for `GET /skill-hub/skills`, mirroring the endpoint's query parameters.
nonisolated struct SkillHubQuery: Equatable, Sendable {
    var query: String?
    var tag: String?
    var securityScanPassed: Bool?
    var sortBy: SkillHubSortField?
    var sortOrder: SkillHubSortOrder?
    var offset: Int?
    var limit: Int?
}
