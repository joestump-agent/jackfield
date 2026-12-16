//
//  MockFetchSkillsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Safety: Only used within serialized @MainActor test methods.
final class MockFetchSkillsUseCase: FetchSkillsUseCaseProtocol, @unchecked Sendable {
    var result = SkillDiscoveryResult(skills: [])
    var executeHandler: (@Sendable () async -> SkillDiscoveryResult)?
    var executeCallCount = 0
    var uploadedSkills: [(displayTitle: String?, file: MultipartFileData)] = []
    var uploadResult: Result<SkillInfo, Error> = .success(
        SkillInfo(
            id: "litellm_skill_mock",
            displayTitle: "Mock Skill",
            description: nil,
            latestVersion: nil,
            source: "custom",
            type: "skill",
            createdAt: nil,
            updatedAt: nil,
            searchScore: nil
        )
    )
    var deletedSkillIds: [String] = []
    var deleteError: Error?
    var hubListResult: Result<SkillHubListResponse, Error> = .success(SkillHubListResponse(skills: []))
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
    var hubInstallHandler: (@Sendable (String) async throws -> SkillInfo)?
    private(set) var hubInstalledNames: [String] = []

    func execute() async -> SkillDiscoveryResult {
        executeCallCount += 1
        if let executeHandler { return await executeHandler() }
        return result
    }

    func uploadSkill(displayTitle: String?, file: MultipartFileData) async throws -> SkillInfo {
        uploadedSkills.append((displayTitle: displayTitle, file: file))
        return try uploadResult.get()
    }

    func deleteSkill(skillId: String) async throws {
        if let deleteError { throw deleteError }
        deletedSkillIds.append(skillId)
    }

    func fetchSkillHubSkills(_ query: SkillHubQuery) async throws -> SkillHubListResponse {
        hubFetchCallCount += 1
        hubRequestedQueries.append(query.query)
        hubRequestedTags.append(query.tag)
        hubRequestedOffsets.append(query.offset)
        hubRequestedLimits.append(query.limit)
        hubRequestedSortBy.append(query.sortBy)
        hubRequestedSortOrder.append(query.sortOrder)
        return try hubListResult.get()
    }

    func fetchSkillHubSkill(name: String) async throws -> SkillHubSkill {
        hubDetailNames.append(name)
        return try hubDetailResult.get()
    }

    func fetchSkillHubSkillContent(name: String) async throws -> String {
        hubContentNames.append(name)
        return try hubContentResult.get()
    }

    func installSkillHubSkill(name: String) async throws -> SkillInfo {
        hubInstalledNames.append(name)
        if let hubInstallHandler { return try await hubInstallHandler(name) }
        return try uploadResult.get()
    }
}
