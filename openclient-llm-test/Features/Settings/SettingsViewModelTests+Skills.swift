//
//  SettingsViewModelTests+Skills.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
extension SettingsViewModelTests {
    func test_fetchSkills_populatesAvailableSkills_andRetainsEnabledIds() async {
        // Given
        let skillA = makeSkill(id: "litellm_skill_a")
        let skillB = makeSkill(id: "litellm_skill_b")
        mockSettingsManager.enabledSkillIds = ["litellm_skill_b"]
        mockFetchSkills.result = SkillDiscoveryResult(skills: [skillA, skillB])

        // When
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills && state.availableSkills == [skillA, skillB]
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.enabledSkillIds, [skillB.id])
        XCTAssertNil(loadedState.skillsError)
    }

    func test_fetchSkills_prunesEnabledIdsMissingOnServer() async {
        // Given
        mockSettingsManager.enabledSkillIds = ["litellm_skill_gone"]
        mockFetchSkills.result = SkillDiscoveryResult(skills: [makeSkill(id: "litellm_skill_a")])

        // When
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills && state.availableSkills.count == 1
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertTrue(loadedState.enabledSkillIds.isEmpty)
        XCTAssertTrue(mockSettingsManager.enabledSkillIds.isEmpty)
    }

    func test_fetchSkills_failure_keepsEnabledIdsAndReportsError() async {
        // Given
        mockSettingsManager.enabledSkillIds = ["litellm_skill_a"]
        mockFetchSkills.result = SkillDiscoveryResult(skills: [], errorMessage: "boom")

        // When
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills && state.skillsError != nil
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertTrue(loadedState.availableSkills.isEmpty)
        XCTAssertEqual(loadedState.enabledSkillIds, ["litellm_skill_a"])
        XCTAssertEqual(loadedState.skillsError, "boom")
    }

    func test_skillToggled_persistsEnabledIdsThroughSettingsManager() async {
        // Given
        let skillA = makeSkill(id: "litellm_skill_a")
        let skillB = makeSkill(id: "litellm_skill_b")
        mockFetchSkills.result = SkillDiscoveryResult(skills: [skillA, skillB])
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills && state.availableSkills.count == 2
        }

        // When
        sut.send(.skillToggled(skillId: skillA.id, enabled: true))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.enabledSkillIds, [skillA.id])
        XCTAssertEqual(Set(mockSettingsManager.enabledSkillIds), [skillA.id])

        // When
        sut.send(.skillsToggled(skillIds: [skillA.id, skillB.id], enabled: true))

        // Then
        guard case .loaded(let updatedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(updatedState.enabledSkillIds, Set([skillA.id, skillB.id]))
        XCTAssertEqual(Set(mockSettingsManager.enabledSkillIds), Set([skillA.id, skillB.id]))

        // When
        sut.send(.skillToggled(skillId: skillB.id, enabled: false))

        // Then
        guard case .loaded(let finalState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(finalState.enabledSkillIds, [skillA.id])
        XCTAssertEqual(Set(mockSettingsManager.enabledSkillIds), [skillA.id])
    }

    func test_skillUploadRequested_uploadsZipAndRefreshes() async {
        // Given
        mockFetchSkills.result = SkillDiscoveryResult(skills: [])
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills
        }
        let zipData = Data([0x50, 0x4B, 0x03, 0x04])

        // When
        sut.send(.skillUploadRequested(data: zipData, fileName: "my-skill.zip"))
        await waitUntil {
            self.mockFetchSkills.uploadedSkills.count == 1 && self.mockFetchSkills.executeCallCount >= 2
        }

        // Then
        let upload = try? XCTUnwrap(mockFetchSkills.uploadedSkills.first)
        XCTAssertEqual(upload?.displayTitle, "my-skill")
        XCTAssertEqual(upload?.file.fileName, "my-skill.zip")
        XCTAssertEqual(upload?.file.field, "files[]")
        XCTAssertEqual(upload?.file.mimeType, "application/zip")
        XCTAssertEqual(upload?.file.data, zipData)
    }

    func test_skillDeleteRequested_removesSkillAndEnabledId() async {
        // Given
        let skillA = makeSkill(id: "litellm_skill_a")
        mockSettingsManager.enabledSkillIds = ["litellm_skill_a"]
        mockFetchSkills.result = SkillDiscoveryResult(skills: [skillA])
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills && state.availableSkills.count == 1
        }

        // When
        sut.send(.skillDeleteRequested(skillId: skillA.id))
        await waitUntil {
            self.mockFetchSkills.deletedSkillIds == ["litellm_skill_a"]
        }

        // Then
        XCTAssertTrue(mockSettingsManager.enabledSkillIds.isEmpty)
    }

    func test_skillSettingsNotification_refreshesEnabledIdsFromSettings() async {
        // Given
        let skillA = makeSkill(id: "litellm_skill_a")
        mockFetchSkills.result = SkillDiscoveryResult(skills: [skillA])
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills && state.availableSkills.count == 1
        }
        XCTAssertTrue(mockSettingsManager.enabledSkillIds.isEmpty)

        // When
        mockSettingsManager.enabledSkillIds = ["litellm_skill_a"]
        NotificationCenter.default.post(name: .skillSettingsDidChange, object: nil)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return state.enabledSkillIds == ["litellm_skill_a"]
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.enabledSkillIds, [skillA.id])
    }

    // MARK: - Skill Hub

    func test_fetchSkillHub_populatesSkillsTagsAndPaging() async {
        // Given
        mockFetchSkills.hubListResult = .success(SkillHubListResponse(
            skills: [
                makeHubSkill(id: "hub_skill_a", name: "skill-a"),
                makeHubSkill(id: "hub_skill_b", name: "skill-b")
            ],
            count: 57,
            nextOffset: 50,
            tags: ["alpha", "beta"]
        ))

        // When
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills
        }
        sut.send(.fetchSkillHubTapped)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkills && state.hubSkills.count == 2
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.hubSkills.map(\.name), ["skill-a", "skill-b"])
        XCTAssertEqual(loadedState.hubTags, ["alpha", "beta"])
        XCTAssertEqual(loadedState.hubTotalCount, 57)
        XCTAssertEqual(loadedState.hubNextOffset, 50)
        XCTAssertNil(loadedState.hubError)
        XCTAssertEqual(mockFetchSkills.hubRequestedOffsets, [0])
        XCTAssertEqual(mockFetchSkills.hubRequestedLimits, [SettingsViewModel.skillHubPageSize])
    }

    func test_fetchSkillHub_queryAndSortFlowThroughToUseCase() async {
        // Given
        mockFetchSkills.hubListResult = .success(SkillHubListResponse(skills: [], count: 0))
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills
        }

        // When
        sut.send(.skillHubQueryChanged("pdf"))
        sut.send(.skillHubTagChanged("alpha"))
        sut.send(.skillHubSortChanged(field: .downloadCount, order: .desc))
        await waitUntil {
            self.mockFetchSkills.hubFetchCallCount >= 2
        }

        // Then
        XCTAssertEqual(mockFetchSkills.hubRequestedQueries.last, "pdf")
        XCTAssertEqual(mockFetchSkills.hubRequestedTags.last, "alpha")
        XCTAssertEqual(mockFetchSkills.hubRequestedSortBy.last, .downloadCount)
        XCTAssertEqual(mockFetchSkills.hubRequestedSortOrder.last, .desc)
        // Query-only updates do not fetch; tag and sort changes each trigger a reset fetch.
        XCTAssertEqual(mockFetchSkills.hubRequestedOffsets, [0, 0])
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.hubQuery, "pdf")
        XCTAssertEqual(loadedState.hubSelectedTag, "alpha")
        XCTAssertEqual(loadedState.hubSortBy, .downloadCount)
        XCTAssertEqual(loadedState.hubSortOrder, .desc)
    }

    func test_skillHubTagChanged_togglesSelectionOffWhenSameTagTapped() async {
        // Given
        mockFetchSkills.hubListResult = .success(SkillHubListResponse(skills: [], count: 0, tags: ["alpha"]))
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills
        }
        sut.send(.skillHubTagChanged("alpha"))
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkills && state.hubSelectedTag == "alpha"
        }

        // When
        sut.send(.skillHubTagChanged("alpha"))
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkills && state.hubSelectedTag == nil
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertNil(loadedState.hubSelectedTag)
    }

    func test_loadMoreSkillHub_appendsAndDeduplicatesSkills() async {
        // Given
        let firstPage = SkillHubListResponse(
            skills: [makeHubSkill(id: "hub_skill_a", name: "skill-a")],
            count: 3,
            nextOffset: 1
        )
        let secondPage = SkillHubListResponse(
            skills: [
                makeHubSkill(id: "hub_skill_a", name: "skill-a"),
                makeHubSkill(id: "hub_skill_b", name: "skill-b")
            ],
            count: 3,
            nextOffset: nil
        )
        mockFetchSkills.hubListResult = .success(firstPage)
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills
        }
        sut.send(.fetchSkillHubTapped)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkills && state.hubSkills.count == 1
        }
        mockFetchSkills.hubListResult = .success(secondPage)

        // When
        sut.send(.loadMoreSkillHubTapped)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkills && state.hubSkills.count == 2
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.hubSkills.map(\.id), ["hub_skill_a", "hub_skill_b"])
        XCTAssertNil(loadedState.hubNextOffset)
        XCTAssertEqual(mockFetchSkills.hubRequestedOffsets, [0, 1])
    }

    func test_fetchSkillHub_failure_reportsErrorAndKeepsStateUsable() async {
        // Given
        mockFetchSkills.hubListResult = .success(SkillHubListResponse(skills: [], count: 0))
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills
        }
        mockFetchSkills.hubListResult = .failure(APIError.serverUnreachable)

        // When
        sut.send(.fetchSkillHubTapped)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkills && state.hubError != nil
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertNotNil(loadedState.hubError)
        XCTAssertTrue(loadedState.hubSkills.isEmpty)
    }

    func test_skillHubSkillSelected_loadsDetailAndContent() async {
        // Given
        mockFetchSkills.hubListResult = .success(SkillHubListResponse(
            skills: [makeHubSkill(id: "hub_skill_a", name: "skill-a")],
            count: 1
        ))
        mockFetchSkills.hubDetailResult = .success(
            SkillHubSkill(id: "hub_skill_a", name: "skill-a", version: "2.0.0")
        )
        mockFetchSkills.hubContentResult = .success("# Skill A\n\nDo the thing.")
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills
        }
        sut.send(.fetchSkillHubTapped)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkills && state.hubSkills.count == 1
        }

        // When
        sut.send(.skillHubSkillSelected(name: "skill-a"))
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkillContent && state.hubSkillContent != nil
        }

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(mockFetchSkills.hubDetailNames, ["skill-a"])
        XCTAssertEqual(mockFetchSkills.hubContentNames, ["skill-a"])
        XCTAssertEqual(loadedState.selectedHubSkill?.version, "2.0.0")
        XCTAssertEqual(loadedState.hubSkillContent, "# Skill A\n\nDo the thing.")
        XCTAssertNil(loadedState.hubContentError)
    }

    func test_skillHubDetailDismissed_clearsSelectionAndContent() async {
        // Given
        mockFetchSkills.hubListResult = .success(SkillHubListResponse(
            skills: [makeHubSkill(id: "hub_skill_a", name: "skill-a")],
            count: 1
        ))
        sut.send(.viewAppeared)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingSkills
        }
        sut.send(.fetchSkillHubTapped)
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkills && state.hubSkills.count == 1
        }
        sut.send(.skillHubSkillSelected(name: "skill-a"))
        await waitUntil {
            guard case .loaded(let state) = self.sut.state else { return false }
            return !state.isLoadingHubSkillContent && state.selectedHubSkill != nil
        }

        // When
        sut.send(.skillHubDetailDismissed)

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertNil(loadedState.selectedHubSkill)
        XCTAssertNil(loadedState.hubSkillContent)
        XCTAssertFalse(loadedState.isLoadingHubSkillContent)
    }

    private func makeHubSkill(id: String, name: String) -> SkillHubSkill {
        SkillHubSkill(
            id: id,
            name: name,
            description: "Hub skill \(name)",
            version: "1.0.0",
            securityScanPassed: true,
            visibility: "public",
            keywords: ["test"]
        )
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
