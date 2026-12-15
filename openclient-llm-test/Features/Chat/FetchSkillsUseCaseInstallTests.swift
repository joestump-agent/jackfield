//
//  FetchSkillsUseCaseInstallTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class FetchSkillsUseCaseInstallTests: XCTestCase {
    private var repository: InstallSkillsRepository!
    private var sut: FetchSkillsUseCase!

    override func setUp() async throws {
        try await super.setUp()
        repository = InstallSkillsRepository()
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)
    }

    override func tearDown() async throws {
        sut = nil
        repository = nil
        try await super.tearDown()
    }

    func test_installSkillHubSkill_storedArchive_uploadsItInsideASkillFolder() async throws {
        // Given: the Hub serves SKILL.md at the archive root.
        repository.archiveResult = .success(SkillArchiveFixture.make([
            ("SKILL.md", "# PDF Summarizer"),
            ("scripts/run.py", "print('run')")
        ]))

        // When
        let skill = try await sut.installSkillHubSkill(name: "pdf-summarizer")

        // Then
        XCTAssertEqual(skill.id, "litellm_skill_installed")
        XCTAssertEqual(repository.archiveNames, ["pdf-summarizer"])
        XCTAssertEqual(repository.createdDisplayTitle, "pdf-summarizer")
        let file = try XCTUnwrap(repository.createdFile)
        XCTAssertEqual(file.field, "files[]")
        XCTAssertEqual(file.fileName, "pdf-summarizer.zip")
        XCTAssertEqual(file.mimeType, "application/zip")
        XCTAssertEqual(SkillArchiveFixture.contentsByPath(in: file.data), [
            "pdf-summarizer/SKILL.md": "# PDF Summarizer",
            "pdf-summarizer/scripts/run.py": "print('run')"
        ])
    }

    func test_installSkillHubSkill_noStoredArchive_throwsWithoutUploading() async {
        // Given: LiteLLM answers 404 for an entry that only points at a repository.
        repository.archiveResult = .failure(APIError.httpError(statusCode: 404))

        // When / Then
        do {
            _ = try await sut.installSkillHubSkill(name: "skills-repository")
            XCTFail("Expected installSkillHubSkill to throw")
        } catch {
            XCTAssertEqual(error as? SkillHubInstallError, .noStoredArchive)
        }
        XCTAssertNil(repository.createdFile)
    }

    func test_installSkillHubSkill_archiveWithSeveralSkills_throwsWithoutUploading() async {
        // Given
        repository.archiveResult = .success(SkillArchiveFixture.make([
            ("first/SKILL.md", "# First"),
            ("second/SKILL.md", "# Second")
        ]))

        // When / Then
        do {
            _ = try await sut.installSkillHubSkill(name: "skills-repository")
            XCTFail("Expected installSkillHubSkill to throw")
        } catch {
            XCTAssertEqual(error as? SkillHubInstallError, .unreadableArchive)
        }
        XCTAssertNil(repository.createdFile)
    }

    func test_installSkillHubSkill_serverFailure_passesTheErrorOn() async {
        // Given
        repository.archiveResult = .failure(APIError.serverUnreachable)

        // When / Then
        do {
            _ = try await sut.installSkillHubSkill(name: "pdf-summarizer")
            XCTFail("Expected installSkillHubSkill to throw")
        } catch {
            XCTAssertEqual(error as? APIError, .serverUnreachable)
        }
    }
}

// Safety: Only used within serialized @MainActor test methods.
private final class InstallSkillsRepository: SkillsRepositoryProtocol, @unchecked Sendable {
    var archiveResult: Result<Data, Error> = .failure(APIError.httpError(statusCode: 404))
    private(set) var archiveNames: [String] = []
    private(set) var createdDisplayTitle: String?
    private(set) var createdFile: MultipartFileData?

    func fetchSkills(limit: Int?, afterId: String?, beforeId: String?) async throws -> SkillsListResponse {
        SkillsListResponse(data: [])
    }

    func createSkill(displayTitle: String?, file: MultipartFileData) async throws -> SkillInfo {
        createdDisplayTitle = displayTitle
        createdFile = file
        return SkillInfo(
            id: "litellm_skill_installed",
            displayTitle: displayTitle,
            description: nil,
            latestVersion: nil,
            source: "custom",
            type: "skill",
            createdAt: nil,
            updatedAt: nil,
            searchScore: nil
        )
    }

    func deleteSkill(skillId: String) async throws -> DeleteSkillResponse {
        DeleteSkillResponse(id: skillId, type: "skill_deleted")
    }

    func fetchSkillHubSkills(_ query: SkillHubQuery) async throws -> SkillHubListResponse {
        SkillHubListResponse(skills: [])
    }

    func fetchSkillHubSkill(name: String) async throws -> SkillHubSkill {
        SkillHubSkill(id: "hub_skill_install", name: name)
    }

    func fetchSkillHubSkillContent(name: String) async throws -> String {
        "# Skill"
    }

    func fetchSkillHubSkillArchive(name: String) async throws -> Data {
        archiveNames.append(name)
        return try archiveResult.get()
    }

    func publishSkillHubSkill(file: MultipartFileData) async throws -> SkillHubPublishResult {
        throw APIError.httpError(statusCode: 404)
    }
}
