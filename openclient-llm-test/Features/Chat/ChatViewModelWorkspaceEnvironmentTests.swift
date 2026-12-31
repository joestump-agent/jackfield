//
//  ChatViewModelWorkspaceEnvironmentTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatViewModelWorkspaceEnvironmentTests: XCTestCase {
    private var folder: URL!
    private let settings = MockSettingsManager()

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appending(path: "WorkspaceEnvironment-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder {
            try? FileManager.default.removeItem(at: folder)
        }
        try super.tearDownWithError()
    }

    func test_attachWorkspace_setsTheEnvironmentWithoutGit() throws {
        // Given
        let sut = makeViewModel()

        // When
        sut.send(.codingFolderAttached(folder))

        // Then
        let environment = try XCTUnwrap(loadedState(of: sut).workspaceEnvironment)
        XCTAssertEqual(environment.workingDirectory, try loadedState(of: sut).attachedWorkspace?.root.path)
        XCTAssertNil(environment.git)

        // When
        sut.send(.codingFolderAttached(nil))

        // Then
        XCTAssertNil(try loadedState(of: sut).workspaceEnvironment)
    }

    func test_refreshWorkspaceEnvironment_eachTurn_readsTheCurrentBranch() async throws {
        // Given
        let sut = makeViewModel()
        sut.send(.codingFolderAttached(folder))
        let chatID = try loadedState(of: sut).chatID

        for branch in ["main", "feat/next"] {
            // When
            await sut.refreshWorkspaceEnvironment(
                chatID: chatID, isSupported: true, reader: reader(BranchRunner(branch: branch))
            )

            // Then
            XCTAssertEqual(try loadedState(of: sut).workspaceEnvironment?.git?.branch, branch)
        }
    }

    func test_refreshWorkspaceEnvironment_codingToolsNotAdvertised_runsNothing() async throws {
        // Given
        let sut = makeViewModel()
        sut.send(.codingFolderAttached(folder))
        let chatID = try loadedState(of: sut).chatID
        let runner = BranchRunner(branch: "main")

        // When — an unsupported build, then every coding tool turned off
        await sut.refreshWorkspaceEnvironment(chatID: chatID, isSupported: false, reader: reader(runner))
        settings.disabledBuiltInTools = Set(BuiltInTool.allCases.filter(\.isDesktopCodingTool))
        await sut.refreshWorkspaceEnvironment(chatID: chatID, isSupported: true, reader: reader(runner))

        // Then
        let runCount = await runner.runCount
        XCTAssertEqual(runCount, 0)
        XCTAssertNil(try loadedState(of: sut).workspaceEnvironment?.git)
    }

    func test_refreshWorkspaceEnvironment_folderChangedMeanwhile_dropsTheStaleResult() async throws {
        // Given
        let sut = makeViewModel()
        sut.send(.codingFolderAttached(folder))
        let chatID = try loadedState(of: sut).chatID
        let runner = BranchRunner(branch: "main") { await sut.send(.codingFolderAttached(nil)) }

        // When
        await sut.refreshWorkspaceEnvironment(chatID: chatID, isSupported: true, reader: reader(runner))

        // Then
        XCTAssertNil(try loadedState(of: sut).workspaceEnvironment)
    }

    // MARK: - Helpers

    private func reader(_ runner: BranchRunner) -> DesktopGitStateReader {
        DesktopGitStateReader(runner: runner, executable: "/git")
    }

    private func loadedState(of sut: ChatViewModel) throws -> ChatViewModel.LoadedState {
        guard case .loaded(let loadedState) = sut.state else { throw NotLoaded() }
        return loadedState
    }

    private func makeViewModel() -> ChatViewModel {
        ChatViewModel(
            isPrivateChat: true,
            state: .loaded(ChatViewModel.LoadedState(
                selectedModel: LLMModel(id: "gpt-4", capabilities: [.functionCalling]),
                availableMCPTools: [],
                failedMCPServerIds: [],
                enabledMCPToolIds: [],
                mcpDiscoveryScope: UUID().uuidString
            )),
            settingsManager: settings
        )
    }
}

private struct NotLoaded: Error {}

/// Answers every git command with one branch name, after an optional step that runs meanwhile.
private actor BranchRunner: ShellCommandRunning {
    private(set) var runCount = 0
    private let branch: String
    private let meanwhile: (@Sendable () async -> Void)?

    init(branch: String, meanwhile: (@Sendable () async -> Void)? = nil) {
        self.branch = branch
        self.meanwhile = meanwhile
    }

    func run(_ command: ShellCommand) async throws -> ShellCommandResult {
        runCount += 1
        await meanwhile?()
        return ShellCommandResult(exitCode: 0, output: branch)
    }
}
