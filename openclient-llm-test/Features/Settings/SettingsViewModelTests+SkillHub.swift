//
//  SettingsViewModelTests+SkillHub.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
extension SettingsViewModelTests {
    // MARK: - Detail

    func test_skillHubSkillSelected_keepsListDownloadCountWhenDetailOmitsIt() async {
        // Given: LiteLLM reports download_count only on the list endpoint.
        mockFetchSkills.hubDetailResult = .success(
            SkillHubSkill(id: "hub_skill_a", name: "skill-a", version: "2.0.0")
        )
        await loadHub(skills: [makeHubSkill("a", downloadCount: 42)])

        // When
        await selectHubSkill("skill-a")

        // Then
        XCTAssertEqual(hubState?.selectedHubSkill?.version, "2.0.0")
        XCTAssertEqual(hubState?.selectedHubSkill?.downloadCount, 42)
    }

    func test_skillHubSkillSelected_contentNotFound_showsDetailWithoutError() async {
        // Given: LiteLLM answers 404 for skills without a stored archive.
        mockFetchSkills.hubDetailResult = .success(
            SkillHubSkill(id: "hub_skill_a", name: "skill-a", version: "2.0.0")
        )
        mockFetchSkills.hubContentResult = .failure(APIError.httpError(statusCode: 404))
        await loadHub(skills: [makeHubSkill("a")])

        // When
        await selectHubSkill("skill-a")

        // Then
        XCTAssertEqual(hubState?.selectedHubSkill?.version, "2.0.0")
        XCTAssertNil(hubState?.hubSkillContent)
        XCTAssertNil(hubState?.hubContentError)
    }

    func test_skillHubSkillSelected_contentFailure_reportsError() async {
        // Given
        mockFetchSkills.hubContentResult = .failure(APIError.httpError(statusCode: 500))
        await loadHub(skills: [makeHubSkill("a")])

        // When
        await selectHubSkill("skill-a")

        // Then
        XCTAssertNotNil(hubState?.hubContentError)
    }

    func test_skillHubSkillSelected_detailFailure_stillShowsContent() async {
        // Given
        let skill = makeHubSkill("a")
        mockFetchSkills.hubDetailResult = .failure(APIError.httpError(statusCode: 500))
        mockFetchSkills.hubContentResult = .success("# Skill A")
        await loadHub(skills: [skill])

        // When
        await selectHubSkill("skill-a")

        // Then
        XCTAssertEqual(hubState?.selectedHubSkill, skill)
        XCTAssertEqual(hubState?.hubSkillContent, "# Skill A")
        XCTAssertNil(hubState?.hubContentError)
    }

    func test_skillHubSkillSelected_removesFrontMatterFromContent() async {
        // Given
        mockFetchSkills.hubContentResult = .success("""
        ---
        name: skill-a
        description: Does the thing
        ---

        # Skill A

        ---

        Do the thing.
        """)
        await loadHub(skills: [makeHubSkill("a")])

        // When
        await selectHubSkill("skill-a")

        // Then
        XCTAssertEqual(hubState?.hubSkillContent, "# Skill A\n\n---\n\nDo the thing.")
    }

    // MARK: - Paging

    func test_loadMoreSkillHub_ignoresSearchTextThatWasNotSubmitted() async {
        // Given
        await loadHub(skills: [makeHubSkill("a")], nextOffset: 50)
        sut.send(.skillHubQueryChanged("pdf"))

        // When
        sut.send(.loadMoreSkillHubTapped)
        await waitUntil { self.hubState?.isLoadingHubSkills == false }

        // Then
        XCTAssertEqual(mockFetchSkills.hubRequestedOffsets.last, 50)
        XCTAssertEqual(mockFetchSkills.hubRequestedQueries.last, .some(nil))
    }

    func test_loadMoreSkillHub_afterFailedTagChange_continuesTheLoadedList() async {
        // Given
        await loadHub(skills: [makeHubSkill("a")], nextOffset: 50)
        mockFetchSkills.hubListResult = .failure(APIError.serverUnreachable)
        sut.send(.skillHubTagChanged("alpha"))
        await waitUntil { self.hubState?.hubError != nil }

        // When
        sut.send(.loadMoreSkillHubTapped)
        await waitUntil { self.hubState?.isLoadingHubSkills == false }

        // Then
        XCTAssertEqual(mockFetchSkills.hubRequestedOffsets.last, 50)
        XCTAssertEqual(mockFetchSkills.hubRequestedTags.last, .some(nil))
    }

    // MARK: - Server change

    func test_saveTapped_serverChanged_clearsSkillHub() async {
        // Given
        await loadHub(skills: [makeHubSkill("a")], nextOffset: 50)
        await selectHubSkill("skill-a")
        sut.send(.skillHubQueryChanged("pdf"))

        // When
        sut.send(.serverURLChanged("https://other.example.com"))
        sut.send(.saveTapped)

        // Then
        XCTAssertEqual(hubState?.isSaved, true)
        XCTAssertEqual(hubState?.hubSkills, [])
        XCTAssertEqual(hubState?.hubTotalCount, 0)
        XCTAssertEqual(hubState?.hubQuery, "")
        XCTAssertNil(hubState?.hubNextOffset)
        XCTAssertNil(hubState?.selectedHubSkill)
        XCTAssertNil(hubState?.hubSkillContent)
    }

    // MARK: - Helpers

    private var hubState: SettingsViewModel.LoadedState? {
        guard case .loaded(let state) = sut.state else { return nil }
        return state
    }

    private func loadHub(skills: [SkillHubSkill], nextOffset: Int? = nil) async {
        mockFetchSkills.hubListResult = .success(SkillHubListResponse(
            skills: skills,
            count: skills.count,
            nextOffset: nextOffset,
            tags: ["alpha"]
        ))
        sut.send(.viewAppeared)
        await waitUntil { self.hubState?.isLoadingSkills == false }
        sut.send(.fetchSkillHubTapped)
        await waitUntil { self.hubState?.isLoadingHubSkills == false && self.hubState?.hubSkills == skills }
    }

    private func selectHubSkill(_ name: String) async {
        sut.send(.skillHubSkillSelected(name: name))
        await waitUntil { self.hubState?.isLoadingHubSkillContent == false }
    }

    private func makeHubSkill(_ suffix: String, downloadCount: Int? = nil) -> SkillHubSkill {
        SkillHubSkill(id: "hub_skill_\(suffix)", name: "skill-\(suffix)", downloadCount: downloadCount)
    }
}
