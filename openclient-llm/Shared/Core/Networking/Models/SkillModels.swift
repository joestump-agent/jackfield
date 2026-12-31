//
//  SkillModels.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - SkillInfo

nonisolated struct SkillInfo: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let displayTitle: String?
    let description: String?
    let latestVersion: String?
    let source: String?
    let type: String?
    let createdAt: String?
    let updatedAt: String?
    let searchScore: Double?

    var displayName: String {
        MCPDisplayText.sanitize(
            displayTitle ?? id,
            fallback: String(localized: "Skill"),
            maximumLength: 160
        )
    }

    var displayDescription: String? {
        description.map {
            MCPDisplayText.sanitize($0, fallback: displayName, maximumLength: 500)
        }
    }
}

// MARK: - Skills list response

nonisolated struct SkillsListResponse: Decodable, Sendable {
    let data: [SkillInfo]
    let firstId: String?
    let lastId: String?
    let hasMore: Bool

    init(data: [SkillInfo], firstId: String? = nil, lastId: String? = nil, hasMore: Bool = false) {
        self.data = data
        self.firstId = firstId
        self.lastId = lastId
        self.hasMore = hasMore
    }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self),
           let data = try? container.decode([SkillInfo].self, forKey: .data) {
            self.data = data
            firstId = try container.decodeIfPresent(String.self, forKey: .firstId)
            lastId = try container.decodeIfPresent(String.self, forKey: .lastId)
            hasMore = (try? container.decode(Bool.self, forKey: .hasMore)) ?? false
            return
        }
        self.data = try [SkillInfo](from: decoder)
        firstId = nil
        lastId = nil
        hasMore = false
    }

    private enum CodingKeys: String, CodingKey {
        case data
        case firstId
        case lastId
        case hasMore
    }
}

// MARK: - Delete skill response

nonisolated struct DeleteSkillResponse: Decodable, Sendable {
    let id: String
    let type: String?
}

// MARK: - Skills container

/// One `container.skills` entry: `{"skill_id": "..."}`.
nonisolated struct SkillContainerEntry: Encodable, Sendable {
    let skillId: String

    enum CodingKeys: String, CodingKey {
        case skillId = "skill_id"
    }
}

/// LiteLLM `container` payload for `POST /chat/completions`:
/// `{"skills": [{"skill_id": "..."}]}`. The LiteLLM skills hook turns each entry into a
/// tool plus an injected SKILL.md system-prompt section server-side.
nonisolated struct SkillContainer: Encodable, Sendable {
    let skills: [SkillContainerEntry]

    init(skillIds: [String]) {
        skills = skillIds.map { SkillContainerEntry(skillId: $0) }
    }

    var hasServerSideSandboxSkills: Bool {
        skills.contains { $0.skillId.hasPrefix("litellm_skill_") }
    }
}

// MARK: - Skill generated files

/// Files produced by the LiteLLM skills sandbox, attached to a completion as
/// `_litellm_generated_files`: `[{name, mime_type, content_base64}]`.
nonisolated struct SkillGeneratedFile: Decodable, Sendable {
    let name: String
    let mimeType: String?
    /// The file's bytes, decoded once with the reply that carries them. Nil when the base64 text is invalid.
    let data: Data?

    init(name: String, mimeType: String?, contentBase64: String) {
        self.name = name
        self.mimeType = mimeType
        data = Data(base64Encoded: contentBase64)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            mimeType: try container.decodeIfPresent(String.self, forKey: .mimeType),
            contentBase64: try container.decode(String.self, forKey: .contentBase64)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case mimeType
        case contentBase64
    }

    /// Size limits for sandbox-generated files, shared by attachment building and context encoding.
    nonisolated static let maximumBytes = 25 * 1_024 * 1_024
    nonisolated static let maximumTextCharacters = 100_000
}

// MARK: - Skill generated file inspection

/// Resolves the real content type of a sandbox-generated file from its magic bytes,
/// falling back to the declared MIME type and then the file extension.
nonisolated enum SkillGeneratedFileInspector {
    static func resolveMimeType(data: Data, declared: String?, fileName: String) -> String {
        if let sniffed = sniffedMimeType(data), !sniffed.isEmpty {
            return sniffed
        }
        if let declared, !declared.isEmpty {
            return declared
        }
        return mimeType(fromExtension: (fileName as NSString).pathExtension) ?? "application/octet-stream"
    }

    static func isImage(mimeType: String) -> Bool {
        mimeType.hasPrefix("image/")
    }

    private static func sniffedMimeType(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if bytes.starts(with: Array("GIF8".utf8)) { return "image/gif" }
        if bytes.starts(with: Array("%PDF".utf8)) { return "application/pdf" }
        if bytes.starts(with: Array("RIFF".utf8)), bytes.count >= 12,
           Array(bytes[8..<12]) == Array("WEBP".utf8) { return "image/webp" }
        if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return "application/zip" }
        return nil
    }

    private static func mimeType(fromExtension pathExtension: String) -> String? {
        switch pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "pdf": return "application/pdf"
        case "csv": return "text/csv"
        case "json": return "application/json"
        case "txt", "md": return "text/plain"
        case "zip": return "application/zip"
        default: return nil
        }
    }
}
