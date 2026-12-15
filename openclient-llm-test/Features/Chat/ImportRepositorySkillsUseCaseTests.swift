//
//  ImportRepositorySkillsUseCaseTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ImportRepositorySkillsUseCaseTests: XCTestCase {
    private let repositoryArchive = SkillArchiveFixture.make([
        ("owner-skills-abc123/skills/pdf/SKILL.md", "---\nname: pdf\ndescription: Reads PDFs.\n---\n"),
        ("owner-skills-abc123/skills/pdf/scripts/merge.py", "print('merge')"),
        ("owner-skills-abc123/skills/xlsx/SKILL.md", "---\nname: xlsx\ndescription: Builds sheets.\n---\n")
    ])

    func test_findSkills_downloadedRepository_listsItsSkillFolders() async throws {
        // Given
        let archiveRepository = StubArchiveRepository(result: .success(GitRepositoryArchive(
            data: repositoryArchive, ref: "main"
        )))
        let sut = makeSUT(archiveRepository: archiveRepository, skillsRepository: PublishingSkillsRepository())
        let location = try GitRepositoryLocation(parsing: "github.com/owner/skills", customKind: .gitea)

        // When
        let scan = try await sut.findSkills(in: location, ref: nil, accessToken: "token-12345")

        // Then
        XCTAssertEqual(scan.skills.map(\.path), ["skills/pdf", "skills/xlsx"])
        XCTAssertEqual(scan.ref, "main")
        XCTAssertEqual(scan.location, location)
        XCTAssertEqual(archiveRepository.requestedTokens, ["token-12345"])
    }

    func test_findSkills_downloadFails_passesTheErrorOn() async throws {
        // Given
        let archiveRepository = StubArchiveRepository(result: .failure(GitRepositoryDownloadError.notFound))
        let sut = makeSUT(archiveRepository: archiveRepository, skillsRepository: PublishingSkillsRepository())
        let location = try GitRepositoryLocation(parsing: "github.com/owner/skills", customKind: .gitea)

        // When / Then
        do {
            _ = try await sut.findSkills(in: location, ref: nil, accessToken: nil)
            XCTFail("Expected the download error")
        } catch {
            XCTAssertEqual(error as? GitRepositoryDownloadError, .notFound)
        }
    }

    func test_publish_skillFolder_uploadsOnlyThatFolderAsOneSkill() async throws {
        // Given
        let skillsRepository = PublishingSkillsRepository()
        skillsRepository.result = .success(.published(SkillHubSkill(id: "hub_pdf", name: "pdf")))
        let (sut, scan) = try await makeScan(skillsRepository: skillsRepository)
        let skill = try XCTUnwrap(scan.skills.first)

        // When
        let outcome = try await sut.publish(skill, from: scan)

        // Then
        XCTAssertEqual(outcome, .published(name: "pdf"))
        let file = try XCTUnwrap(skillsRepository.publishedFiles.first)
        XCTAssertEqual(file.field, "file")
        XCTAssertEqual(file.fileName, "pdf.zip")
        XCTAssertEqual(file.mimeType, "application/zip")
        XCTAssertEqual(try SkillArchive.entryPaths(in: file.data), ["SKILL.md", "scripts/merge.py"])
    }

    func test_publish_serverAnswers_mapsToOutcomesAndErrors() async throws {
        // Given
        let skillsRepository = PublishingSkillsRepository()
        let (sut, scan) = try await makeScan(skillsRepository: skillsRepository)
        let skill = try XCTUnwrap(scan.skills.last)

        // When / Then
        skillsRepository.result = .success(.pendingReview(submissionId: "sub_1"))
        let pending = try await sut.publish(skill, from: scan)
        XCTAssertEqual(pending, .pendingReview)
        skillsRepository.result = .failure(APIError.httpError(statusCode: 409))
        let existing = try await sut.publish(skill, from: scan)
        XCTAssertEqual(existing, .alreadyInHub)
        let errors: [(status: Int, expected: RepositorySkillImportError)] = [
            (403, .notAllowed), (413, .skillTooLarge), (422, .rejected)
        ]
        for (status, expected) in errors {
            skillsRepository.result = .failure(APIError.httpError(statusCode: status))
            do {
                _ = try await sut.publish(skill, from: scan)
                XCTFail("Expected \(expected) for HTTP \(status)")
            } catch {
                XCTAssertEqual(error as? RepositorySkillImportError, expected)
            }
        }
    }

    // MARK: - Helpers

    private func makeSUT(
        archiveRepository: StubArchiveRepository,
        skillsRepository: PublishingSkillsRepository
    ) -> ImportRepositorySkillsUseCase {
        ImportRepositorySkillsUseCase(
            archiveRepository: archiveRepository,
            skillsRepository: skillsRepository,
            settingsManager: MockSettingsManager()
        )
    }

    private func makeScan(
        skillsRepository: PublishingSkillsRepository
    ) async throws -> (ImportRepositorySkillsUseCase, RepositorySkillScan) {
        let archiveRepository = StubArchiveRepository(result: .success(GitRepositoryArchive(
            data: repositoryArchive, ref: nil
        )))
        let sut = makeSUT(archiveRepository: archiveRepository, skillsRepository: skillsRepository)
        let location = try GitRepositoryLocation(parsing: "github.com/owner/skills", customKind: .gitea)
        return (sut, try await sut.findSkills(in: location, ref: nil, accessToken: nil))
    }
}

// MARK: - Doubles

// Safety: Only used within serialized @MainActor test methods.
private final class StubArchiveRepository: GitRepositoryArchiveRepositoryProtocol, @unchecked Sendable {
    let result: Result<GitRepositoryArchive, Error>
    private(set) var requestedTokens: [String?] = []

    init(result: Result<GitRepositoryArchive, Error>) {
        self.result = result
    }

    func downloadArchive(
        of location: GitRepositoryLocation,
        ref: String?,
        accessToken: String?
    ) async throws -> GitRepositoryArchive {
        requestedTokens.append(accessToken)
        return try result.get()
    }
}

// Safety: Only used within serialized @MainActor test methods.
private final class PublishingSkillsRepository: SkillsRepositoryProtocol, @unchecked Sendable {
    var result: Result<SkillHubPublishResult, Error> = .failure(APIError.httpError(statusCode: 500))
    private(set) var publishedFiles: [MultipartFileData] = []

    func fetchSkills(limit: Int?, afterId: String?, beforeId: String?) async throws -> SkillsListResponse {
        SkillsListResponse(data: [])
    }

    func createSkill(displayTitle: String?, file: MultipartFileData) async throws -> SkillInfo {
        throw APIError.httpError(statusCode: 500)
    }

    func deleteSkill(skillId: String) async throws -> DeleteSkillResponse {
        throw APIError.httpError(statusCode: 500)
    }

    func fetchSkillHubSkills(_ query: SkillHubQuery) async throws -> SkillHubListResponse {
        SkillHubListResponse(skills: [])
    }

    func fetchSkillHubSkill(name: String) async throws -> SkillHubSkill {
        throw APIError.httpError(statusCode: 404)
    }

    func fetchSkillHubSkillContent(name: String) async throws -> String {
        throw APIError.httpError(statusCode: 404)
    }

    func fetchSkillHubSkillArchive(name: String) async throws -> Data {
        throw APIError.httpError(statusCode: 404)
    }

    func publishSkillHubSkill(file: MultipartFileData) async throws -> SkillHubPublishResult {
        publishedFiles.append(file)
        return try result.get()
    }
}
