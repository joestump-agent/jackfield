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
    private var settings: MockSettingsManager!
    private var folder: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        try super.setUpWithError()
        settings = MockSettingsManager()
        folder = fileManager.temporaryDirectory.appending(path: "DesktopCodingToolsTests-" + UUID().uuidString)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder {
            try? fileManager.removeItem(at: folder)
        }
        settings = nil
        try super.tearDownWithError()
    }

    func test_appendDesktopCodingTools_unsupportedBuildWithSavedFolder_appendsNothing() throws {
        // Given
        settings.desktopCodingWorkspacePath = try XCTUnwrap(folder).path
        var tools: [any ChatToolProtocol] = []

        // When
        try makeViewModel().appendDesktopCodingTools(to: &tools, isSupported: false)

        // Then
        XCTAssertTrue(tools.isEmpty)
    }

    func test_appendDesktopCodingTools_noSavedFolder_appendsNothing() throws {
        // Given
        var tools: [any ChatToolProtocol] = []

        // When
        try makeViewModel().appendDesktopCodingTools(to: &tools, isSupported: true)

        // Then
        XCTAssertTrue(tools.isEmpty)
    }

    func test_appendDesktopCodingTools_missingSavedFolder_appendsNothing() throws {
        // Given
        settings.desktopCodingWorkspacePath = try XCTUnwrap(folder).appending(path: "gone").path
        var tools: [any ChatToolProtocol] = []

        // When
        try makeViewModel().appendDesktopCodingTools(to: &tools, isSupported: true)

        // Then
        XCTAssertTrue(tools.isEmpty)
    }

    private func makeViewModel() throws -> ChatViewModel {
        let model = LLMModel(id: "gpt-4", capabilities: [.functionCalling])
        let loadedState = ChatViewModel.LoadedState(
            selectedModel: model,
            availableMCPTools: [],
            failedMCPServerIds: [],
            enabledMCPToolIds: [],
            mcpDiscoveryScope: settings.mcpAuthorizationScope
        )
        return ChatViewModel(state: .loaded(loadedState), settingsManager: settings)
    }
}
