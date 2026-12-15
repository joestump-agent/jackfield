//
//  SkillRepositoryImportViewModelTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SkillRepositoryImportViewModelTests: XCTestCase {
    private let pdf = makeRepositorySkill(path: "skills/pdf", name: "pdf")
    private let xlsx = makeRepositorySkill(path: "skills/xlsx", name: "xlsx")
    private let badName = makeRepositorySkill(path: "skills/Bad", name: "Bad Name")
    private let tooLarge = makeRepositorySkill(path: "skills/huge", name: "huge", fileCount: 1_001)

    func test_findSkillsTapped_repositoryFound_listsSkillsAndSelectsThePublishableOnes() async throws {
        // Given
        let useCase = MockImportRepositorySkillsUseCase()
        useCase.scanSkills = [pdf, badName, tooLarge]
        useCase.scanRef = "main"
        let sut = SkillRepositoryImportViewModel(repositoryURL: "https://github.com/owner/skills", useCase: useCase)

        // When
        sut.send(.findSkillsTapped)
        await sut.findTask?.value

        // Then
        XCTAssertFalse(sut.state.isFindingSkills)
        XCTAssertEqual(sut.state.scannedRepository, "github.com/owner/skills @ main")
        XCTAssertEqual(sut.state.skills.map(\.path), ["skills/pdf", "skills/Bad", "skills/huge"])
        XCTAssertEqual(sut.state.selectedPaths, ["skills/pdf"])
        XCTAssertEqual(sut.state.selectableSkills.map(\.path), ["skills/pdf", "skills/Bad"])
        XCTAssertEqual(useCase.findRequests.map(\.location.displayName), ["github.com/owner/skills"])
    }

    func test_findSkillsTapped_invalidAddress_reportsTheErrorWithoutDownloading() {
        // Given
        let useCase = MockImportRepositorySkillsUseCase()
        let sut = SkillRepositoryImportViewModel(repositoryURL: "http://github.com/owner/skills", useCase: useCase)

        // When
        sut.send(.findSkillsTapped)

        // Then
        XCTAssertEqual(sut.state.findError, GitRepositoryLocation.ParseError.insecureScheme.errorDescription)
        XCTAssertNil(sut.findTask)
        XCTAssertTrue(useCase.findRequests.isEmpty)
    }

    func test_findSkillsTapped_downloadFails_showsTheError() async {
        // Given
        let useCase = MockImportRepositorySkillsUseCase()
        useCase.findError = GitRepositoryDownloadError.accessDenied
        let sut = SkillRepositoryImportViewModel(repositoryURL: "owner/skills", useCase: useCase)

        // When
        sut.send(.findSkillsTapped)
        await sut.findTask?.value

        // Then
        XCTAssertEqual(sut.state.findError, GitRepositoryDownloadError.accessDenied.errorDescription)
        XCTAssertNil(sut.state.scannedRepository)
    }

    func test_repositoryURLChanged_whileFinding_dropsTheStaleResult() async {
        // Given
        let useCase = MockImportRepositorySkillsUseCase()
        useCase.scanSkills = [pdf]
        useCase.findGate = TestAsyncGate()
        let sut = SkillRepositoryImportViewModel(repositoryURL: "owner/skills", useCase: useCase)
        sut.send(.findSkillsTapped)
        let task = sut.findTask
        await useCase.findStarted.wait()

        // When
        sut.send(.repositoryURLChanged("owner/other"))
        await useCase.findGate?.open()
        await task?.value

        // Then
        XCTAssertFalse(sut.state.isFindingSkills)
        XCTAssertNil(sut.state.scannedRepository)
        XCTAssertTrue(sut.state.skills.isEmpty)
    }

    func test_publishTapped_selectedSkills_recordsEachOutcomeAndRefreshesTheHubOnce() async throws {
        // Given
        let useCase = MockImportRepositorySkillsUseCase()
        useCase.scanSkills = [pdf, xlsx]
        useCase.publishOutcomes = ["skills/pdf": .published(name: "pdf"), "skills/xlsx": .pendingReview]
        let refreshes = CallCounter()
        let sut = SkillRepositoryImportViewModel(repositoryURL: "owner/skills", useCase: useCase) {
            refreshes.count += 1
        }
        sut.send(.findSkillsTapped)
        await sut.findTask?.value

        // When
        sut.send(.publishTapped)
        XCTAssertTrue(sut.state.isPublishing)
        await sut.publishTask?.value

        // Then
        XCTAssertEqual(useCase.publishedPaths, ["skills/pdf", "skills/xlsx"])
        XCTAssertEqual(sut.state.statuses, ["skills/pdf": .published, "skills/xlsx": .pendingReview])
        XCTAssertTrue(sut.state.selectedPaths.isEmpty)
        XCTAssertFalse(sut.state.isPublishing)
        XCTAssertEqual(refreshes.count, 1)
    }

    func test_publishTapped_failureAndExistingName_keepsOnlyTheFailureSelected() async {
        // Given
        let useCase = MockImportRepositorySkillsUseCase()
        useCase.scanSkills = [pdf, xlsx]
        useCase.publishOutcomes = ["skills/pdf": .alreadyInHub]
        useCase.publishErrors = ["skills/xlsx": RepositorySkillImportError.rejected]
        let refreshes = CallCounter()
        let sut = SkillRepositoryImportViewModel(repositoryURL: "owner/skills", useCase: useCase) {
            refreshes.count += 1
        }
        sut.send(.findSkillsTapped)
        await sut.findTask?.value

        // When
        sut.send(.publishTapped)
        await sut.publishTask?.value

        // Then
        XCTAssertEqual(sut.state.statuses["skills/pdf"], .alreadyInHub)
        XCTAssertEqual(
            sut.state.statuses["skills/xlsx"],
            .failed(RepositorySkillImportError.rejected.localizedDescription)
        )
        XCTAssertEqual(sut.state.selectedPaths, ["skills/xlsx"])
        XCTAssertEqual(refreshes.count, 0)
    }

    func test_selectionEvents_onlyTouchSkillsThatFitTheSkillHub() async {
        // Given
        let useCase = MockImportRepositorySkillsUseCase()
        useCase.scanSkills = [pdf, badName, tooLarge]
        let sut = SkillRepositoryImportViewModel(repositoryURL: "owner/skills", useCase: useCase)
        sut.send(.findSkillsTapped)
        await sut.findTask?.value

        // When / Then
        sut.send(.skillToggled(path: "skills/huge"))
        XCTAssertEqual(sut.state.selectedPaths, ["skills/pdf"])
        sut.send(.selectAllTapped)
        XCTAssertEqual(sut.state.selectedPaths, ["skills/pdf", "skills/Bad"])
        sut.send(.skillToggled(path: "skills/pdf"))
        XCTAssertEqual(sut.state.selectedPaths, ["skills/Bad"])
        sut.send(.deselectAllTapped)
        XCTAssertTrue(sut.state.selectedPaths.isEmpty)
        XCTAssertFalse(sut.state.canPublish)
    }

    func test_needsHostKind_onlyForHostsWhoseKindIsUnknown() {
        let sut = SkillRepositoryImportViewModel(repositoryURL: "https://gitlab.com/team/skills")
        XCTAssertFalse(sut.state.needsHostKind)
        sut.send(.repositoryURLChanged("git.example.com/owner/skills"))
        XCTAssertTrue(sut.state.needsHostKind)
        sut.send(.repositoryURLChanged("owner/skills"))
        XCTAssertFalse(sut.state.needsHostKind)
    }
}

// MARK: - Helpers

private func makeRepositorySkill(path: String, name: String, fileCount: Int = 2) -> RepositorySkill {
    RepositorySkill(
        path: path,
        manifest: SkillManifest(name: name, description: "Does \(name) work."),
        fileCount: fileCount,
        unpackedBytes: 2_048,
        largestFileBytes: 1_024,
        packedBytes: 1_500
    )
}

@MainActor
private final class CallCounter {
    var count = 0
}

// MARK: - Doubles

// Safety: Only used within serialized @MainActor test methods; the gates are actors.
private final class MockImportRepositorySkillsUseCase: ImportRepositorySkillsUseCaseProtocol, @unchecked Sendable {
    var scanSkills: [RepositorySkill] = []
    var scanRef: String?
    var findError: Error?
    var findGate: TestAsyncGate?
    let findStarted = TestAsyncGate()
    var publishOutcomes: [String: RepositorySkillPublishOutcome] = [:]
    var publishErrors: [String: Error] = [:]
    private(set) var findRequests: [(location: GitRepositoryLocation, ref: String?)] = []
    private(set) var publishedPaths: [String] = []

    func findSkills(
        in location: GitRepositoryLocation,
        ref: String?,
        accessToken: String?
    ) async throws -> RepositorySkillScan {
        findRequests.append((location, ref))
        await findStarted.open()
        await findGate?.wait()
        if let findError { throw findError }
        return RepositorySkillScan(location: location, ref: scanRef, archive: Data(), skills: scanSkills)
    }

    func publish(
        _ skill: RepositorySkill,
        from scan: RepositorySkillScan
    ) async throws -> RepositorySkillPublishOutcome {
        publishedPaths.append(skill.path)
        if let error = publishErrors[skill.path] { throw error }
        return publishOutcomes[skill.path] ?? .published(name: skill.displayName)
    }
}
