//
//  SkillHubModelsTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SkillHubModelsTests: XCTestCase {
    private static let liteLLMSkillHubPayload = """
    {
    "id":"hub_skill_abc123",
    "name":"pdf-summarizer",
    "description":"Summarizes PDFs",
    "version":"1.2.0",
    "updated_at":"2026-12-02T10:00:00Z",
    "created_at":"2026-12-01T10:00:00Z",
    "created_by":"user-1",
    "approved_by":"admin",
    "published_by":"admin",
    "security_scan_passed":true,
    "visibility":"public",
    "source":{"source":"archive","url":"https://example.com/pdf-summarizer.zip"},
    "import_source":{"url":"https://github.com/acme/skills","ref":"main","path":"pdf-summarizer"},
    "download_url":"https://example.com/skill-hub/skills/pdf-summarizer/archive",
    "content_url":"https://example.com/skill-hub/skills/pdf-summarizer/content",
    "domain":"Productivity",
    "namespace":"workflows",
    "keywords":["pdf","summary"],
    "author":{"name":"Acme","email":"hello@acme.com"},
    "category":"documents",
    "homepage":"https://acme.com",
    "download_count":42
    }
    """

    func test_decodeSkillHubSkill_withLiteLLMPayload_returnsAllFields() throws {
        // Given
        let data = Data(Self.liteLLMSkillHubPayload.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // When
        let skill = try decoder.decode(SkillHubSkill.self, from: data)

        // Then
        XCTAssertEqual(skill.id, "hub_skill_abc123")
        XCTAssertEqual(skill.name, "pdf-summarizer")
        XCTAssertEqual(skill.displayName, "pdf-summarizer")
        XCTAssertEqual(skill.description, "Summarizes PDFs")
        XCTAssertEqual(skill.version, "1.2.0")
        XCTAssertEqual(skill.updatedAt, "2026-12-02T10:00:00Z")
        XCTAssertEqual(skill.createdAt, "2026-12-01T10:00:00Z")
        XCTAssertEqual(skill.createdBy, "user-1")
        XCTAssertEqual(skill.approvedBy, "admin")
        XCTAssertEqual(skill.publishedBy, "admin")
        XCTAssertTrue(skill.securityScanPassed)
        XCTAssertEqual(skill.visibility, "public")
        XCTAssertEqual(skill.source["source"], "archive")
        XCTAssertEqual(skill.importSource?.url, "https://github.com/acme/skills")
        XCTAssertEqual(skill.importSource?.ref, "main")
        XCTAssertEqual(skill.importSource?.path, "pdf-summarizer")
        XCTAssertEqual(skill.downloadUrl, "https://example.com/skill-hub/skills/pdf-summarizer/archive")
        XCTAssertEqual(skill.contentUrl, "https://example.com/skill-hub/skills/pdf-summarizer/content")
        XCTAssertEqual(skill.domain, "Productivity")
        XCTAssertEqual(skill.namespace, "workflows")
        XCTAssertEqual(skill.keywords, ["pdf", "summary"])
        XCTAssertEqual(skill.author?.name, "Acme")
        XCTAssertEqual(skill.author?.email, "hello@acme.com")
        XCTAssertEqual(skill.category, "documents")
        XCTAssertEqual(skill.homepage, "https://acme.com")
        XCTAssertEqual(skill.downloadCount, 42)
    }

    func test_decodeSkillHubSkill_withMinimalPayload_appliesDefaults() throws {
        // Given
        let data = Data("""
        {
        "id":"hub_skill_min",
        "name":"minimal-skill",
        "security_scan_passed":false,
        "visibility":"private",
        "source":{}
        }
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // When
        let skill = try decoder.decode(SkillHubSkill.self, from: data)

        // Then
        XCTAssertEqual(skill.id, "hub_skill_min")
        XCTAssertEqual(skill.name, "minimal-skill")
        XCTAssertNil(skill.description)
        XCTAssertNil(skill.version)
        XCTAssertNil(skill.importSource)
        XCTAssertNil(skill.keywords)
        XCTAssertNil(skill.author)
        XCTAssertNil(skill.downloadCount)
        XCTAssertFalse(skill.securityScanPassed)
        XCTAssertEqual(skill.visibility, "private")
        XCTAssertTrue(skill.source.isEmpty)
    }

    func test_decodeSkillHubSkill_withWhitespaceDescription_treatsItAsNil() throws {
        // Given
        let data = Data("""
        {
        "id":"hub_skill_ws",
        "name":"whitespace-skill",
        "description":"   ",
        "security_scan_passed":false,
        "visibility":"public",
        "source":{}
        }
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // When
        let skill = try decoder.decode(SkillHubSkill.self, from: data)

        // Then
        XCTAssertNil(skill.displayDescription)
    }

    func test_hasStoredArchive_withDownloadURL_isTrueAndHasNoSourceReference() {
        // Given
        let skill = SkillHubSkill(
            id: "hub_skill_a",
            name: "skill-a",
            source: ["source": "archive", "url": "https://example.com/skill-hub/skills/skill-a/archive"],
            downloadUrl: "https://example.com/skill-hub/skills/skill-a/archive"
        )

        // Then
        XCTAssertTrue(skill.hasStoredArchive)
        XCTAssertNil(skill.sourceReference)
    }

    func test_sourceReference_repositoryEntry_namesTheRepositoryAndPath() {
        // Given: LiteLLM leaves download_url empty for an entry that only points at a repository.
        let repository = SkillHubSkill(
            id: "hub_skill_repo",
            name: "skills",
            source: ["source": "github", "repo": "acme/skills"]
        )
        let folder = SkillHubSkill(
            id: "hub_skill_folder",
            name: "pdf",
            source: ["source": "git-subdir", "url": "https://github.com/acme/skills", "path": "skills/pdf"]
        )

        // Then
        XCTAssertFalse(repository.hasStoredArchive)
        XCTAssertEqual(repository.sourceReference, "acme/skills")
        XCTAssertEqual(folder.sourceReference, "https://github.com/acme/skills (skills/pdf)")
    }

    func test_decodeSkillHubListResponse_withLiteLLMPayload_returnsSkillsCountOffsetAndTags() throws {
        // Given
        let data = Data("""
        {
        "skills":[{
        "id":"hub_skill_a",
        "name":"skill-a",
        "security_scan_passed":true,
        "visibility":"public",
        "source":{},
        "keywords":["alpha"]
        }],
        "count":57,
        "next_offset":50,
        "tags":["alpha","beta"]
        }
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // When
        let response = try decoder.decode(SkillHubListResponse.self, from: data)

        // Then
        XCTAssertEqual(response.skills.map(\.name), ["skill-a"])
        XCTAssertEqual(response.count, 57)
        XCTAssertEqual(response.nextOffset, 50)
        XCTAssertEqual(response.tags, ["alpha", "beta"])
    }

    func test_decodeSkillHubListResponse_withoutOptionalFields_appliesDefaults() throws {
        // Given
        let data = Data("""
        {
        "skills":[{
        "id":"hub_skill_a",
        "name":"skill-a",
        "security_scan_passed":false,
        "visibility":"public",
        "source":{}
        }]
        }
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // When
        let response = try decoder.decode(SkillHubListResponse.self, from: data)

        // Then
        XCTAssertEqual(response.count, 1)
        XCTAssertNil(response.nextOffset)
        XCTAssertTrue(response.tags.isEmpty)
    }

    func test_decodeSkillHubListResponse_withMalformedSkill_throws() {
        // Given
        let data = Data(#"{"skills":[{"id":"hub_skill_a"}],"count":1,"next_offset":null,"tags":[]}"#.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // Then
        XCTAssertThrowsError(try decoder.decode(SkillHubListResponse.self, from: data))
    }

    func test_homepageURL_acceptsOnlyWebLinks() {
        // Given
        let homepages = [
            "https://acme.com/skill", "HTTP://acme.com", "tel:5551234", "javascript:alert(1)",
            "acme.com", "https://", ""
        ]

        // When
        let urls = homepages.map { SkillHubSkill(id: "a", name: "a", homepage: $0).homepageURL?.absoluteString }

        // Then
        XCTAssertEqual(urls, ["https://acme.com/skill", "HTTP://acme.com", nil, nil, nil, nil, nil])
    }

    func test_removingFrontMatter_onlyDropsCompleteLeadingBlock() {
        // Then
        XCTAssertEqual(SkillHubSkill.removingFrontMatter(from: "---\r\nname: a\r\n---\r\n# A"), "# A")
        XCTAssertEqual(SkillHubSkill.removingFrontMatter(from: "---\nname: a\n# A"), "---\nname: a\n# A")
        XCTAssertEqual(SkillHubSkill.removingFrontMatter(from: "# A\n---\nB\n---"), "# A\n---\nB\n---")
        XCTAssertEqual(SkillHubSkill.removingFrontMatter(from: ""), "")
    }

    func test_skillHubSortField_rawValuesMatchLiteLLM() {
        // Then
        XCTAssertEqual(SkillHubSortField.name.rawValue, "name")
        XCTAssertEqual(SkillHubSortField.downloadCount.rawValue, "download_count")
        XCTAssertEqual(SkillHubSortField.updatedAt.rawValue, "updated_at")
        XCTAssertEqual(SkillHubSortField.createdAt.rawValue, "created_at")
        XCTAssertEqual(SkillHubSortField.createdBy.rawValue, "created_by")
        XCTAssertEqual(SkillHubSortField.publishedBy.rawValue, "published_by")
        XCTAssertEqual(SkillHubSortField.approvedBy.rawValue, "approved_by")
        XCTAssertEqual(SkillHubSortField.securityScanPassed.rawValue, "security_scan_passed")
        XCTAssertEqual(SkillHubSortOrder.asc.rawValue, "asc")
        XCTAssertEqual(SkillHubSortOrder.desc.rawValue, "desc")
    }

    func test_decodeSkillHubPublishResult_pendingAndPublishedAnswers() throws {
        // Given: LiteLLM's two `SkillHubMutationResponse` shapes.
        let pending = Data(#"""
            {"status": "pending_review", "action": "submitted", "submission_id": "sub_42",
             "proposal": {"name": "pdf", "description": null, "version": "1.0.0", "source": {}}}
            """#.utf8)
        let published = Data(#"{"id": "hub_1", "name": "pdf", "security_scan_passed": true, "source": {}}"#.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // When
        let pendingResult = try decoder.decode(SkillHubPublishResult.self, from: pending)
        let publishedResult = try decoder.decode(SkillHubPublishResult.self, from: published)

        // Then
        XCTAssertEqual(pendingResult, .pendingReview(submissionId: "sub_42"))
        guard case .published(let skill) = publishedResult else {
            return XCTFail("Expected a published skill")
        }
        XCTAssertEqual(skill.name, "pdf")
    }

    func test_sourceRepositoryAddress_prefersTheURLAndSkipsStoredSkills() {
        // Given
        let byURL = SkillHubSkill(id: "a", name: "a", source: ["url": "https://gitlab.com/t/s", "repo": "t/s"])
        let byRepo = SkillHubSkill(id: "b", name: "b", source: ["source": "github", "repo": "owner/skills"])
        let stored = SkillHubSkill(id: "c", name: "c", source: ["repo": "owner/skills"], downloadUrl: "/archive")

        // Then
        XCTAssertEqual(byURL.sourceRepositoryAddress, "https://gitlab.com/t/s")
        XCTAssertEqual(byRepo.sourceRepositoryAddress, "owner/skills")
        XCTAssertNil(stored.sourceRepositoryAddress)
    }
}
