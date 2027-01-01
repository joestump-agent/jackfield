//
//  ChatViewModelDesktopCodingToolsTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatViewModelDesktopCodingToolsTests: XCTestCase {
    private var folder: URL!
    private var store: DesktopWorkspaceStore!
    private var defaultsSuite: String!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = fileManager.temporaryDirectory.appending(path: "DesktopCodingToolsTests-" + UUID().uuidString)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        defaultsSuite = "ChatViewModelDesktopCodingToolsTests-" + UUID().uuidString
        store = DesktopWorkspaceStore(defaults: try XCTUnwrap(UserDefaults(suiteName: defaultsSuite)))
    }

    override func tearDownWithError() throws {
        if let folder {
            try? fileManager.removeItem(at: folder)
        }
        if let defaultsSuite {
            UserDefaults(suiteName: defaultsSuite)?.removePersistentDomain(forName: defaultsSuite)
        }
        try super.tearDownWithError()
    }

    func test_appendDesktopCodingTools_unsupportedBuildWithAttachedFolder_appendsNothing() throws {
        // Given
        var tools: [any ChatToolProtocol] = []
        let loadedState = makeLoadedState(attachedTo: folder)

        // When
        try makeViewModel().appendDesktopCodingTools(to: &tools, loadedState: loadedState, isSupported: false)

        // Then
        XCTAssertTrue(tools.isEmpty)
    }

    func test_appendDesktopCodingTools_noAttachedFolder_appendsNothing() throws {
        // Given
        var tools: [any ChatToolProtocol] = []

        // When
        try makeViewModel().appendDesktopCodingTools(to: &tools, isSupported: true)

        // Then
        XCTAssertTrue(tools.isEmpty)
    }

    func test_appendDesktopCodingTools_attachedFolderMovedAway_appendsNothing() throws {
        // Given
        var tools: [any ChatToolProtocol] = []
        let loadedState = makeLoadedState(attachedTo: try XCTUnwrap(folder).appending(path: "gone"))

        // When
        try makeViewModel().appendDesktopCodingTools(to: &tools, loadedState: loadedState, isSupported: true)

        // Then
        XCTAssertTrue(tools.isEmpty)
    }

    func test_appendDesktopCodingTools_attachedFolder_registersEveryCodingTool() throws {
        // Given
        var tools: [any ChatToolProtocol] = []
        let loadedState = makeLoadedState(attachedTo: folder)

        // When
        try makeViewModel().appendDesktopCodingTools(to: &tools, loadedState: loadedState, isSupported: true)

        // Then
        XCTAssertEqual(tools.map(\.definition.function.name), ["bash", "read", "write", "edit", "ls", "glob", "grep"])
    }

    func test_makeLocalSkillStore_readsSkillFoldersOnlyWithAnAttachedFolder() throws {
        // Given
        let sut = makeViewModel()
        let attached = makeLoadedState(attachedTo: folder)

        // Then
        XCTAssertEqual(sut.makeLocalSkillStore(for: attached, isSupported: true).roots.count, 3)
        XCTAssertTrue(sut.makeLocalSkillStore(for: attached, isSupported: false).roots.isEmpty)
        XCTAssertTrue(sut.makeLocalSkillStore(for: makeLoadedState(), isSupported: true).roots.isEmpty)
    }

    func test_attachWorkspace_beforeFirstMessage_loadsInstructionsAndRemembersFolderOnThisMac() throws {
        // Given
        try writeInstructions("# Project rules\n")
        let sut = makeViewModel()

        // When
        sut.send(.codingFolderAttached(folder))

        // Then
        let loadedState = try XCTUnwrap(sut.state.loadedState)
        XCTAssertEqual(loadedState.attachedWorkspacePath, folder.path)
        XCTAssertEqual(loadedState.workspaceInstructions?.text, "# Project rules\n")
        XCTAssertTrue(loadedState.canChangeAttachedWorkspace)
        XCTAssertEqual(store.workspacePath(for: loadedState.chatID), folder.path)
    }

    func test_attachWorkspace_privateChat_keepsFolderInMemoryOnly() throws {
        // Given
        let sut = makeViewModel(isPrivateChat: true)

        // When
        sut.send(.codingFolderAttached(folder))

        // Then
        let loadedState = try XCTUnwrap(sut.state.loadedState)
        XCTAssertEqual(loadedState.attachedWorkspacePath, folder.path)
        XCTAssertNil(store.workspacePath(for: loadedState.chatID))
    }

    func test_attachWorkspace_chatWithMessages_leavesTheFolderUnchanged() throws {
        // Given
        let loadedState = makeLoadedState(messages: [ChatMessage(role: .user, content: "Hello")])
        let sut = makeViewModel(loadedState: loadedState)

        // When
        sut.send(.codingFolderAttached(folder))

        // Then
        XCTAssertNil(try XCTUnwrap(sut.state.loadedState).attachedWorkspacePath)
        XCTAssertNil(store.workspacePath(for: loadedState.chatID))
    }

    func test_attachWorkspace_nil_beforeFirstMessage_forgetsTheFolder() throws {
        // Given
        let loadedState = makeLoadedState(attachedTo: folder)
        let sut = makeViewModel(loadedState: loadedState)

        // When
        sut.send(.codingFolderAttached(nil))

        // Then
        let updated = try XCTUnwrap(sut.state.loadedState)
        XCTAssertNil(updated.attachedWorkspacePath)
        XCTAssertNil(updated.workspaceInstructions)
        XCTAssertNil(store.workspacePath(for: loadedState.chatID))
    }

    func test_setPrivateChat_onForgetsTheFolderOnDiskAndOffRemembersItAgain() throws {
        // Given
        let sut = makeViewModel()
        sut.send(.codingFolderAttached(folder))
        let chatID = try XCTUnwrap(sut.state.loadedState?.chatID)

        // When
        sut.setPrivateChat(true)

        // Then
        XCTAssertEqual(sut.state.loadedState?.attachedWorkspacePath, folder.path)
        XCTAssertNil(store.workspacePath(for: chatID))

        // When
        sut.setPrivateChat(false)

        // Then
        XCTAssertEqual(store.workspacePath(for: chatID), folder.path)
    }

    func test_conversationLoaded_savedChatWithFolder_restoresItWithItsInstructions() throws {
        // Given
        try writeInstructions("Rules\n")
        let conversation = Conversation(modelId: "gpt-4")
        store.setWorkspacePath(folder.path, for: conversation.id)
        let sut = makeViewModel()

        // When
        sut.send(.conversationLoaded(conversation))

        // Then
        let loadedState = try XCTUnwrap(sut.state.loadedState)
        XCTAssertEqual(loadedState.attachedWorkspacePath, folder.path)
        XCTAssertEqual(loadedState.workspaceInstructions?.text, "Rules\n")
    }

    func test_publishInitialState_savedChatWithFolder_restoresItWithItsInstructions() throws {
        // Given — the chat's view appears, so the chat is rebuilt once the model catalog arrives
        try writeInstructions("Rules\n")
        let conversation = Conversation(modelId: "gpt-4", messages: [ChatMessage(role: .user, content: "Hello")])
        store.setWorkspacePath(folder.path, for: conversation.id)
        let sut = makeViewModel()
        sut.pendingConversation = conversation

        // When
        sut.publishInitialState(models: [LLMModel(id: "gpt-4", capabilities: [.functionCalling])])

        // Then
        let loadedState = try XCTUnwrap(sut.state.loadedState)
        XCTAssertEqual(loadedState.chatID, conversation.id)
        XCTAssertEqual(loadedState.attachedWorkspacePath, folder.path)
        XCTAssertEqual(loadedState.workspaceInstructions?.text, "Rules\n")
    }

    func test_advertisesDesktopCodingTools_modelWithToolsAndFolder_isTrue() {
        // Given
        let loadedState = makeLoadedState(attachedTo: folder)

        // When / Then
        XCTAssertTrue(makeViewModel().advertisesDesktopCodingTools(for: loadedState, isSupported: true))
    }

    func test_advertisesDesktopCodingTools_modelWithoutToolCalling_isFalse() {
        // Given
        var loadedState = makeLoadedState(attachedTo: folder)
        loadedState.selectedModel = LLMModel(id: "plain", capabilities: [])

        // When / Then
        XCTAssertFalse(makeViewModel().advertisesDesktopCodingTools(for: loadedState, isSupported: true))
    }

    func test_advertisesDesktopCodingTools_everyCodingToolTurnedOff_isFalse() {
        // Given
        let settings = MockSettingsManager()
        settings.disabledBuiltInTools = Set(BuiltInTool.allCases.filter(\.isDesktopCodingTool))
        let loadedState = makeLoadedState(attachedTo: folder)
        let sut = ChatViewModel(workspaceStore: store, state: .loaded(loadedState), settingsManager: settings)

        // When / Then
        XCTAssertFalse(sut.advertisesDesktopCodingTools(for: loadedState, isSupported: true))
    }

    func test_conversationLoaded_chatWithoutFolder_clearsThePreviousChatsFolder() throws {
        // Given
        let sut = makeViewModel(loadedState: makeLoadedState(attachedTo: folder))

        // When
        sut.send(.conversationLoaded(Conversation(modelId: "gpt-4")))

        // Then
        let loadedState = try XCTUnwrap(sut.state.loadedState)
        XCTAssertNil(loadedState.attachedWorkspacePath)
        XCTAssertNil(loadedState.workspaceInstructions)
    }

    func test_workspaceContextPrompt_attachedFolder_namesTheFolderAndItsInstructions() throws {
        // Given
        try writeInstructions("Rules\n")
        let sut = makeViewModel()
        sut.send(.codingFolderAttached(folder))
        let loadedState = try XCTUnwrap(sut.state.loadedState)

        // When
        let prompt = sut.workspaceContextPrompt(for: loadedState)

        // Then
        XCTAssertTrue(prompt.contains(try XCTUnwrap(folder).path))
        XCTAssertTrue(prompt.contains("Rules"))
    }

    func test_refreshContextUsage_withAttachedFolder_countsTheWorkspaceContext() throws {
        // Given
        try writeInstructions(String(repeating: "Rule\n", count: 2_000))
        let sut = makeViewModel()
        var withoutFolder = try XCTUnwrap(sut.state.loadedState)
        sut.refreshContextUsage(in: &withoutFolder)
        sut.send(.codingFolderAttached(folder))

        // When
        let withFolder = try XCTUnwrap(sut.state.loadedState)

        // Then
        XCTAssertGreaterThan(
            try XCTUnwrap(withFolder.contextUsage).estimatedInputTokens,
            try XCTUnwrap(withoutFolder.contextUsage).estimatedInputTokens
        )
    }

    func test_appendDesktopCodingTools_attachedFolder_appendsTheToolsInRegistrationOrder() throws {
        // Given
        var tools: [any ChatToolProtocol] = []
        let loadedState = makeLoadedState(attachedTo: folder)

        // When
        try makeViewModel().appendDesktopCodingTools(to: &tools, loadedState: loadedState, isSupported: true)

        // Then
        XCTAssertEqual(
            tools.map { $0.definition.function.name },
            ["bash", "read", "write", "edit", "ls", "glob", "grep"]
        )
    }

    private func writeInstructions(_ text: String) throws {
        try text.write(to: try XCTUnwrap(folder).appending(path: "AGENTS.md"), atomically: true, encoding: .utf8)
    }

    private func makeLoadedState(
        attachedTo url: URL? = nil,
        messages: [ChatMessage] = []
    ) -> ChatViewModel.LoadedState {
        var loadedState = ChatViewModel.LoadedState(
            selectedModel: LLMModel(id: "gpt-4", capabilities: [.functionCalling], maxInputTokens: 100_000),
            availableMCPTools: [],
            failedMCPServerIds: [],
            enabledMCPToolIds: [],
            mcpDiscoveryScope: UUID().uuidString
        )
        loadedState.messages = messages
        loadedState.attachedWorkspacePath = url?.path
        return loadedState
    }

    private func makeViewModel(
        loadedState providedState: ChatViewModel.LoadedState? = nil,
        isPrivateChat: Bool = false
    ) -> ChatViewModel {
        ChatViewModel(
            isPrivateChat: isPrivateChat,
            workspaceStore: store,
            state: .loaded(providedState ?? makeLoadedState()),
            settingsManager: MockSettingsManager()
        )
    }
}

private extension ChatViewModel.State {
    var loadedState: ChatViewModel.LoadedState? {
        if case .loaded(let loadedState) = self { loadedState } else { nil }
    }
}
