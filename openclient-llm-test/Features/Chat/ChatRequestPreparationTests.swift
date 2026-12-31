//
//  ChatRequestPreparationTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatRequestPreparationTests: XCTestCase {
    func test_workspaceContextPrompt_withoutAttachedFolder_isEmpty() {
        // When
        let prompt = ChatRequestPreparation.workspaceContextPrompt(nil, advertisesCodingTools: false)

        // Then
        XCTAssertTrue(prompt.isEmpty)
    }

    func test_workspaceContextPrompt_folderWithoutInstructions_namesTheFolderAndTheTools() {
        // Given
        let instructions = DesktopWorkspaceInstructions(workspacePath: "/Users/example/project", content: .absent)

        // When
        let prompt = ChatRequestPreparation.workspaceContextPrompt(instructions, advertisesCodingTools: true)

        // Then
        XCTAssertTrue(prompt.contains("/Users/example/project"))
        XCTAssertTrue(prompt.contains("Coding tools work in that folder"))
        XCTAssertFalse(prompt.contains("AGENTS.md"))
    }

    func test_workspaceContextPrompt_withoutCodingTools_omitsTheToolSentence() {
        // Given
        let instructions = DesktopWorkspaceInstructions(workspacePath: "/Users/example/project", content: .absent)

        // When
        let prompt = ChatRequestPreparation.workspaceContextPrompt(instructions, advertisesCodingTools: false)

        // Then
        XCTAssertFalse(prompt.contains("Coding tools work in that folder"))
    }

    func test_workspaceContextPrompt_withInstructions_carriesThemAsProjectInstructions() {
        // Given
        let instructions = DesktopWorkspaceInstructions(
            workspacePath: "/Users/example/project", content: .text("Run the linter.\n", truncated: true)
        )

        // When
        let prompt = ChatRequestPreparation.workspaceContextPrompt(instructions, advertisesCodingTools: true)

        // Then
        XCTAssertTrue(prompt.contains("AGENTS.md"))
        XCTAssertTrue(prompt.hasSuffix("Run the linter.\n"))
    }

    func test_workspaceContextPrompt_withUnreadableInstructions_saysSoWithoutContent() {
        // Given
        let instructions = DesktopWorkspaceInstructions(workspacePath: "/Users/example/project", content: .unreadable)

        // When
        let prompt = ChatRequestPreparation.workspaceContextPrompt(instructions, advertisesCodingTools: true)

        // Then
        XCTAssertTrue(prompt.contains("not a readable text file"))
    }

    func test_workspaceContextPrompt_claudeInstructions_namesThatFile() {
        // Given
        let instructions = DesktopWorkspaceInstructions(
            workspacePath: "/Users/example/project", fileName: "CLAUDE.md", content: .text("Rules", truncated: false)
        )

        // When
        let prompt = ChatRequestPreparation.workspaceContextPrompt(instructions, advertisesCodingTools: true)

        // Then
        XCTAssertTrue(prompt.contains("The folder's CLAUDE.md holds the project instructions"))
        XCTAssertFalse(prompt.contains("AGENTS.md"))
    }

    func test_workspaceContextPrompt_withCodingTools_placesTheEnvironmentBeforeTheInstructions() throws {
        // Given
        let instructions = DesktopWorkspaceInstructions(
            workspacePath: "/Users/example/project", content: .text("Run the linter.", truncated: false)
        )
        let environment = DesktopWorkspaceEnvironment.current(workingDirectory: "/Users/example/project")

        // When
        let prompt = ChatRequestPreparation.workspaceContextPrompt(
            instructions, environment: environment, advertisesCodingTools: true
        )

        // Then
        let block = try XCTUnwrap(prompt.range(of: environment.prompt))
        let rules = try XCTUnwrap(prompt.range(of: "Run the linter."))
        XCTAssertLessThan(block.upperBound, rules.lowerBound)
    }

    func test_workspaceContextPrompt_withoutCodingTools_omitsTheEnvironment() {
        // Given
        let instructions = DesktopWorkspaceInstructions(workspacePath: "/Users/example/project", content: .absent)
        let environment = DesktopWorkspaceEnvironment.current(workingDirectory: "/Users/example/project")

        // When
        let prompt = ChatRequestPreparation.workspaceContextPrompt(
            instructions, environment: environment, advertisesCodingTools: false
        )

        // Then
        XCTAssertFalse(prompt.contains("Environment"))
    }

    func test_effectiveSystemPrompt_placesTheWorkspaceContextBeforeTheConversationPrompt() throws {
        // When
        let prompt = ChatRequestPreparation.effectiveSystemPrompt(
            profileContext: "Profile",
            memoryContext: "Memory",
            workspaceContext: "Attached folder",
            conversationSystemPrompt: "Conversation"
        )

        // Then
        let profile = try XCTUnwrap(prompt.range(of: "Profile")).lowerBound
        let memory = try XCTUnwrap(prompt.range(of: "Memory")).lowerBound
        let workspace = try XCTUnwrap(prompt.range(of: "Attached folder")).lowerBound
        let conversation = try XCTUnwrap(prompt.range(of: "Conversation")).lowerBound
        XCTAssertTrue(prompt.hasSuffix("Conversation"))
        XCTAssertLessThan(profile, memory)
        XCTAssertLessThan(memory, workspace)
        XCTAssertLessThan(workspace, conversation)
    }

    func test_effectiveSystemPrompt_withoutWorkspaceContext_addsNothing() {
        // When
        let prompt = ChatRequestPreparation.effectiveSystemPrompt(
            profileContext: "", memoryContext: "", workspaceContext: "  ", conversationSystemPrompt: "Conversation"
        )

        // Then
        XCTAssertEqual(prompt, "Conversation")
    }
}
