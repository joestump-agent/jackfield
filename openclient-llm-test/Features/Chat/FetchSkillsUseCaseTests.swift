//
//  FetchSkillsUseCaseTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class FetchSkillsUseCaseTests: XCTestCase {
    func test_execute_returnsSkillsFromRepository() async {
        // Given
        let repository = MockSkillsRepository()
        repository.listResult = .success(SkillsListResponse(data: [makeSkill(id: "litellm_skill_a")]))
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When
        let result = await sut.execute()

        // Then
        XCTAssertEqual(result.skills.map(\.id), ["litellm_skill_a"])
        XCTAssertNil(result.errorMessage)
        XCTAssertEqual(repository.requestedLimit, 100)
    }

    func test_execute_paginatesUntilHasMoreIsFalse() async {
        // Given
        let repository = MockSkillsRepository()
        repository.listResults = [
            .success(SkillsListResponse(
                data: [makeSkill(id: "litellm_skill_a")],
                firstId: "litellm_skill_a", lastId: "litellm_skill_a", hasMore: true
            )),
            .success(SkillsListResponse(
                data: [makeSkill(id: "litellm_skill_b")],
                firstId: "litellm_skill_b", lastId: "litellm_skill_b", hasMore: false
            ))
        ]
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When
        let result = await sut.execute()

        // Then
        XCTAssertEqual(result.skills.map(\.id), ["litellm_skill_a", "litellm_skill_b"])
        XCTAssertEqual(repository.requestedAfterIds, [nil, "litellm_skill_a"])
        XCTAssertEqual(repository.fetchCallCount, 2)
    }

    func test_execute_paginationStopsWhenLastIdRepeats() async {
        // Given
        let repository = MockSkillsRepository()
        repository.listResults = [
            .success(SkillsListResponse(
                data: [makeSkill(id: "litellm_skill_a")],
                firstId: "litellm_skill_a", lastId: "litellm_skill_a", hasMore: true
            )),
            .success(SkillsListResponse(
                data: [makeSkill(id: "litellm_skill_a")],
                firstId: "litellm_skill_a", lastId: "litellm_skill_a", hasMore: true
            ))
        ]
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When
        let result = await sut.execute()

        // Then
        // The second page repeats the first cursor, so pagination stops after fetching it and
        // the duplicated skill is deduplicated by ID.
        XCTAssertEqual(repository.fetchCallCount, 2)
        XCTAssertEqual(repository.requestedAfterIds, [nil, "litellm_skill_a"])
        XCTAssertEqual(result.skills.map(\.id), ["litellm_skill_a"])
    }

    func test_execute_withoutServerURL_returnsEmptyResult() async {
        // Given
        let repository = MockSkillsRepository()
        let settings = MockSettingsManager()
        settings.serverBaseURL = ""
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When
        let result = await sut.execute()

        // Then
        XCTAssertTrue(result.skills.isEmpty)
        XCTAssertNil(result.errorMessage)
        XCTAssertEqual(repository.fetchCallCount, 0)
    }

    func test_execute_repositoryFails_returnsErrorMessage() async {
        // Given
        let repository = MockSkillsRepository()
        repository.listError = APIError.serverUnreachable
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When
        let result = await sut.execute()

        // Then
        XCTAssertTrue(result.skills.isEmpty)
        XCTAssertNotNil(result.errorMessage)
    }

    func test_execute_configurationChangesDuringFetch_discardsResult() async {
        // Given
        let gate = SkillFetchGate()
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        settings.apiKey = "first-key"
        let sut = FetchSkillsUseCase(repository: GatedSkillsRepository(gate: gate), settingsManager: settings)
        let task = Task { await sut.execute() }
        for _ in 0..<100 {
            if await gate.started { break }
            await Task.yield()
        }

        // When
        settings.apiKey = "second-key"
        await gate.resume(skills: [makeSkill(id: "litellm_skill_a")])
        let result = await task.value

        // Then
        XCTAssertTrue(result.skills.isEmpty)
    }

    func test_uploadSkill_createsSkillThroughRepository() async throws {
        // Given
        let repository = MockSkillsRepository()
        repository.createResult = .success(makeSkill(id: "litellm_skill_new"))
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)
        let file = MultipartFileData(
            field: "files[]",
            data: Data([0x01, 0x02]),
            fileName: "skill.zip",
            mimeType: "application/zip"
        )

        // When
        let skill = try await sut.uploadSkill(displayTitle: "skill", file: file)

        // Then
        XCTAssertEqual(skill.id, "litellm_skill_new")
        XCTAssertEqual(repository.createdDisplayTitle, "skill")
        XCTAssertEqual(repository.createdFile?.fileName, "skill.zip")
        XCTAssertEqual(repository.createdFile?.data, file.data)
    }

    func test_deleteSkill_deletesThroughRepository() async throws {
        // Given
        let repository = MockSkillsRepository()
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When
        try await sut.deleteSkill(skillId: "litellm_skill_a")

        // Then
        XCTAssertEqual(repository.deletedSkillIds, ["litellm_skill_a"])
    }

    func test_fetchSkillHubSkills_passesFiltersThroughToRepository() async throws {
        // Given
        let repository = MockSkillsRepository()
        repository.hubListResult = .success(SkillHubListResponse(
            skills: [SkillHubSkill(id: "hub_skill_a", name: "skill-a")],
            count: 1,
            nextOffset: nil,
            tags: ["alpha"]
        ))
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When
        let response = try await sut.fetchSkillHubSkills(SkillHubQuery(
            query: "pdf",
            tag: "alpha",
            securityScanPassed: true,
            sortBy: .downloadCount,
            sortOrder: .desc,
            offset: 50,
            limit: 25
        ))

        // Then
        XCTAssertEqual(response.skills.map(\.id), ["hub_skill_a"])
        XCTAssertEqual(response.tags, ["alpha"])
        XCTAssertEqual(repository.hubRequestedQueries, ["pdf"])
        XCTAssertEqual(repository.hubRequestedTags, ["alpha"])
        XCTAssertEqual(repository.hubRequestedOffsets, [50])
        XCTAssertEqual(repository.hubRequestedLimits, [25])
        XCTAssertEqual(repository.hubRequestedSortBy, [.downloadCount])
        XCTAssertEqual(repository.hubRequestedSortOrder, [.desc])
    }

    func test_fetchSkillHubSkills_repositoryFails_throws() async {
        // Given
        let repository = MockSkillsRepository()
        repository.hubListError = APIError.serverUnreachable
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When / Then
        do {
            _ = try await sut.fetchSkillHubSkills(SkillHubQuery(
                query: nil, tag: nil, securityScanPassed: nil,
                sortBy: nil, sortOrder: nil, offset: 0, limit: 50
            ))
            XCTFail("Expected fetchSkillHubSkills to throw")
        } catch {
            XCTAssertEqual(error as? APIError, .serverUnreachable)
        }
    }

    func test_fetchSkillHubSkill_andContent_resolveThroughRepository() async throws {
        // Given
        let repository = MockSkillsRepository()
        repository.hubDetailResult = .success(SkillHubSkill(id: "hub_skill_a", name: "skill-a", version: "1.0.0"))
        repository.hubContentResult = .success("# Skill A")
        let settings = MockSettingsManager()
        settings.serverBaseURL = "https://example.com"
        let sut = FetchSkillsUseCase(repository: repository, settingsManager: settings)

        // When
        let skill = try await sut.fetchSkillHubSkill(name: "skill-a")
        let content = try await sut.fetchSkillHubSkillContent(name: "skill-a")

        // Then
        XCTAssertEqual(skill.version, "1.0.0")
        XCTAssertEqual(content, "# Skill A")
        XCTAssertEqual(repository.hubDetailNames, ["skill-a"])
        XCTAssertEqual(repository.hubContentNames, ["skill-a"])
    }

    // MARK: - Helpers

    private func makeSkill(id: String) -> SkillInfo {
        SkillInfo(
            id: id,
            displayTitle: "Skill \(id)",
            description: nil,
            latestVersion: nil,
            source: "custom",
            type: "skill",
            createdAt: "2026-12-01T10:00:00Z",
            updatedAt: "2026-12-01T10:00:00Z",
            searchScore: nil
        )
    }
}

// Safety: Only used within serialized @MainActor test methods.
private final class MockSkillsRepository: SkillsRepositoryProtocol, @unchecked Sendable {
    var listResult: Result<SkillsListResponse, Error>?
    var listResults: [Result<SkillsListResponse, Error>] = []
    var listError: Error?
    var createResult: Result<SkillInfo, Error> = .success(
        SkillInfo(
            id: "litellm_skill_default",
            displayTitle: nil,
            description: nil,
            latestVersion: nil,
            source: "custom",
            type: "skill",
            createdAt: nil,
            updatedAt: nil,
            searchScore: nil
        )
    )
    var deleteError: Error?
    private(set) var fetchCallCount = 0
    private(set) var requestedLimit: Int?
    private(set) var requestedAfterIds: [String?] = []
    private(set) var createdDisplayTitle: String?
    private(set) var createdFile: MultipartFileData?
    private(set) var deletedSkillIds: [String] = []
    var hubListResult: Result<SkillHubListResponse, Error>?
    var hubListResults: [Result<SkillHubListResponse, Error>] = []
    var hubListError: Error?
    var hubDetailResult: Result<SkillHubSkill, Error> = .success(
        SkillHubSkill(id: "hub_skill_default", name: "mock-hub-skill")
    )
    var hubContentResult: Result<String, Error> = .success("# Mock Hub Skill")
    private(set) var hubFetchCallCount = 0
    private(set) var hubRequestedQueries: [String?] = []
    private(set) var hubRequestedTags: [String?] = []
    private(set) var hubRequestedOffsets: [Int?] = []
    private(set) var hubRequestedLimits: [Int?] = []
    private(set) var hubRequestedSortBy: [SkillHubSortField?] = []
    private(set) var hubRequestedSortOrder: [SkillHubSortOrder?] = []
    private(set) var hubDetailNames: [String] = []
    private(set) var hubContentNames: [String] = []
    var hubArchiveResult: Result<Data, Error> = .failure(APIError.httpError(statusCode: 404))
    private(set) var hubArchiveNames: [String] = []

    func fetchSkills(limit: Int?, afterId: String?, beforeId: String?) async throws -> SkillsListResponse {
        fetchCallCount += 1
        requestedLimit = limit
        requestedAfterIds.append(afterId)
        if let listError { throw listError }
        if !listResults.isEmpty {
            return try listResults.removeFirst().get()
        }
        return try listResult?.get() ?? SkillsListResponse(data: [])
    }

    func createSkill(displayTitle: String?, file: MultipartFileData) async throws -> SkillInfo {
        createdDisplayTitle = displayTitle
        createdFile = file
        return try createResult.get()
    }

    func deleteSkill(skillId: String) async throws -> DeleteSkillResponse {
        deletedSkillIds.append(skillId)
        if let deleteError { throw deleteError }
        return DeleteSkillResponse(id: skillId, type: "skill_deleted")
    }

    func fetchSkillHubSkills(_ query: SkillHubQuery) async throws -> SkillHubListResponse {
        hubFetchCallCount += 1
        hubRequestedQueries.append(query.query)
        hubRequestedTags.append(query.tag)
        hubRequestedOffsets.append(query.offset)
        hubRequestedLimits.append(query.limit)
        hubRequestedSortBy.append(query.sortBy)
        hubRequestedSortOrder.append(query.sortOrder)
        if let hubListError { throw hubListError }
        if !hubListResults.isEmpty {
            return try hubListResults.removeFirst().get()
        }
        return try hubListResult?.get() ?? SkillHubListResponse(skills: [])
    }

    func fetchSkillHubSkill(name: String) async throws -> SkillHubSkill {
        hubDetailNames.append(name)
        return try hubDetailResult.get()
    }

    func fetchSkillHubSkillContent(name: String) async throws -> String {
        hubContentNames.append(name)
        return try hubContentResult.get()
    }

    func fetchSkillHubSkillArchive(name: String) async throws -> Data {
        hubArchiveNames.append(name)
        return try hubArchiveResult.get()
    }

    func publishSkillHubSkill(file: MultipartFileData) async throws -> SkillHubPublishResult {
        throw APIError.httpError(statusCode: 404)
    }
}

private actor SkillFetchGate {
    private(set) var started = false
    private var continuation: CheckedContinuation<SkillsListResponse, Never>?

    func wait() async -> SkillsListResponse {
        started = true
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func resume(skills: [SkillInfo]) {
        let response = SkillsListResponse(data: skills)
        continuation?.resume(returning: response)
        continuation = nil
    }
}

private struct GatedSkillsRepository: SkillsRepositoryProtocol {
    let gate: SkillFetchGate

    func fetchSkills(limit: Int?, afterId: String?, beforeId: String?) async throws -> SkillsListResponse {
        await gate.wait()
    }

    func createSkill(displayTitle: String?, file: MultipartFileData) async throws -> SkillInfo {
        SkillInfo(
            id: "litellm_skill_gated",
            displayTitle: nil,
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
        _ = await gate.wait()
        return SkillHubListResponse(skills: [])
    }

    func fetchSkillHubSkill(name: String) async throws -> SkillHubSkill {
        SkillHubSkill(id: "hub_skill_gated", name: name)
    }

    func fetchSkillHubSkillContent(name: String) async throws -> String {
        "# Gated Hub Skill"
    }

    func fetchSkillHubSkillArchive(name: String) async throws -> Data {
        throw APIError.httpError(statusCode: 404)
    }

    func publishSkillHubSkill(file: MultipartFileData) async throws -> SkillHubPublishResult {
        throw APIError.httpError(statusCode: 404)
    }
}
