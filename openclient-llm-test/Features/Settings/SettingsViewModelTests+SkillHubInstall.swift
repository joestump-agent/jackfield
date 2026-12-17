//
//  SettingsViewModelTests+SkillHubInstall.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
extension SettingsViewModelTests {
    func test_skillHubInstallRequested_success_listsTheSkillAsInstalled() async {
        // Given
        let hubSkill = SkillHubSkill(id: "hub_skill_pdf", name: "pdf-summarizer")
        let installed = makeInstalledSkill(title: "pdf-summarizer")
        await loadSkills()
        mockFetchSkills.uploadResult = .success(installed)
        mockFetchSkills.result = SkillDiscoveryResult(skills: [installed])

        // When
        sut.send(.skillHubInstallRequested(name: "pdf-summarizer"))
        await waitUntil {
            self.installState?.installingHubSkillNames.isEmpty == true
                && self.installState?.isLoadingSkills == false
                && self.mockFetchSkills.executeCallCount == 2
        }

        // Then
        XCTAssertEqual(mockFetchSkills.hubInstalledNames, ["pdf-summarizer"])
        XCTAssertEqual(installState?.availableSkills, [installed])
        XCTAssertEqual(installState?.isHubSkillInstalled(hubSkill), true)
        XCTAssertNil(installState?.hubInstallError)
        XCTAssertEqual(installState?.enabledSkillIds, [])
    }

    func test_skillHubInstallRequested_failure_reportsTheErrorAndInstallsNothing() async {
        // Given
        await loadSkills()
        mockFetchSkills.hubInstallHandler = { _ in throw SkillHubInstallError.noStoredArchive }

        // When
        sut.send(.skillHubInstallRequested(name: "skills-repository"))
        await waitUntil { self.installState?.hubInstallError != nil }

        // Then
        XCTAssertEqual(installState?.hubInstallError, SkillHubInstallError.noStoredArchive.localizedDescription)
        XCTAssertEqual(installState?.installingHubSkillNames, [])
        XCTAssertEqual(installState?.availableSkills, [])
    }

    func test_skillHubInstallRequested_whileInstalling_startsOnlyOneInstall() async {
        // Given
        let gate = SkillInstallGate()
        let installed = makeInstalledSkill(title: "pdf-summarizer")
        await loadSkills()
        mockFetchSkills.hubInstallHandler = { _ in
            await gate.wait()
            return installed
        }

        // When
        sut.send(.skillHubInstallRequested(name: "pdf-summarizer"))
        sut.send(.skillHubInstallRequested(name: "pdf-summarizer"))
        await waitUntil { self.mockFetchSkills.hubInstalledNames.count == 1 }
        XCTAssertEqual(installState?.installingHubSkillNames, ["pdf-summarizer"])
        await gate.open()
        await waitUntil { self.installState?.installingHubSkillNames.isEmpty == true }

        // Then
        XCTAssertEqual(mockFetchSkills.hubInstalledNames, ["pdf-summarizer"])
    }

    func test_saveTapped_serverChanged_dropsAnInstallThatIsStillRunning() async {
        // Given
        let gate = SkillInstallGate()
        let installed = makeInstalledSkill(title: "pdf-summarizer")
        await loadSkills()
        mockFetchSkills.hubInstallHandler = { _ in
            await gate.wait()
            return installed
        }
        sut.send(.skillHubInstallRequested(name: "pdf-summarizer"))
        await waitUntil { self.mockFetchSkills.hubInstalledNames.count == 1 }

        // When
        sut.send(.serverURLChanged("https://other.example.com"))
        sut.send(.saveTapped)
        await gate.open()
        await waitUntil { self.installState?.isLoadingSkills == false }
        for _ in 0..<20 { await Task.yield() }

        // Then: the skill went to the previous server, so it is not shown for this one.
        XCTAssertEqual(installState?.installingHubSkillNames, [])
        XCTAssertEqual(installState?.availableSkills, [])
        XCTAssertNil(installState?.hubInstallError)
    }

    // MARK: - Helpers

    private var installState: SettingsViewModel.LoadedState? {
        guard case .loaded(let state) = sut.state else { return nil }
        return state
    }

    private func loadSkills() async {
        sut.send(.viewAppeared)
        await waitUntil { self.installState?.isLoadingSkills == false && self.mockFetchSkills.executeCallCount == 1 }
    }

    private func makeInstalledSkill(title: String) -> SkillInfo {
        SkillInfo(
            id: "litellm_skill_\(title)",
            displayTitle: title,
            description: nil,
            latestVersion: nil,
            source: "custom",
            type: "skill",
            createdAt: nil,
            updatedAt: nil,
            searchScore: nil
        )
    }
}

/// Holds an install open until the test lets it finish.
private actor SkillInstallGate {
    private var isOpen = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}
