//
//  SessionInfoProjectionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SessionInfoProjectionTests: XCTestCase {
    func test_modelProjection_includesMetadataWithoutConversationContent() throws {
        // Given
        let cursor = UUID()
        let attachment = ChatMessage.Attachment(
            type: .image,
            fileName: "private-image.png",
            mimeType: "image/png",
            fileRelativePath: "private-path",
            transientData: Data("attachment-secret".utf8)
        )
        let message = ChatMessage(
            role: .assistant,
            content: "prompt-secret",
            reasoningContent: "reasoning-secret",
            attachments: [attachment],
            tokenUsage: TokenUsage(promptTokens: 2, completionTokens: 3, totalTokens: 5)
        )
        let conversation = Conversation(
            title: "Visible title",
            modelId: "stored-model",
            serverId: "server-id",
            systemPrompt: "system-secret",
            contextWindowTokens: 4_096,
            contextSummary: "summary-secret",
            contextSummaryCursorMessageId: cursor,
            messages: [message],
            tags: [ConversationTag(name: "tag-one", color: .orange)],
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 60)
        )
        let model = LLMModel(
            id: "effective-model",
            ownedBy: "owner",
            capabilities: [.text, .vision],
            providerName: "Provider",
            maxInputTokens: 4_096,
            maxOutputTokens: 1_024
        )

        // When
        let info = SessionInfoProjection.model(input: ModelSessionInfoInput(
            localID: conversation.id,
            conversation: conversation,
            messages: conversation.messages,
            selectedModel: model,
            storedModelID: conversation.modelId,
            configuration: ChatModelConfiguration(
                parameters: ModelParameters(temperature: 0.2, maxTokens: 100, topP: 0.8),
                contextWindowTokens: 4_096
            ),
            contextUsage: ContextUsage(
                estimatedInputTokens: 20,
                maxInputTokens: 4_096,
                excludedMessageCount: 1,
                compactedMessageCount: 2,
                isLatestTurnOverBudget: true
            ),
            showsTokenUsage: true,
            isPrivate: false
        ))

        // Then
        XCTAssertEqual(row(info, String(localized: "Title"))?.value, "Visible title")
        XCTAssertEqual(row(info, String(localized: "Stored model ID"))?.value, "stored-model")
        XCTAssertEqual(row(info, String(localized: "Server ID"))?.value, "server-id")
        XCTAssertEqual(row(info, String(localized: "Context summary"))?.value, String(localized: "Yes"))
        XCTAssertEqual(row(info, String(localized: "Summary cursor"))?.value, cursor.uuidString)
        XCTAssertEqual(row(info, String(localized: "Total tokens"))?.value, "5")
        XCTAssertNotNil(row(info, String(localized: "Estimated context")))
        let values = rowValues(info.sections)
        for forbidden in [
            "prompt-secret", "reasoning-secret", "system-secret", "summary-secret",
            "private-image.png", "private-path", "attachment-secret"
        ] {
            XCTAssertFalse(values.contains(forbidden), "Projected info contains \(forbidden)")
        }
    }

    func test_agentProjection_omitsCredentialsOAuthMetadataAndRawCardSecurity() throws {
        // Given
        let record = A2AAgentRecord(
            cardURL: "https://agent.example.com/.well-known/agent-card.json",
            endpointURL: "https://agent.example.com/rpc",
            tenant: "tenant",
            name: "Agent",
            description: "Description",
            skills: [],
            authentication: .apiKey,
            headerName: "header-secret",
            securitySchemeName: "scheme-secret",
            cardOpenIDConnectURL: "oauth-secret",
            supportsStreaming: true,
            scopes: ["scope-secret"],
            apiKeyLocation: "query",
            signInToken: .idToken,
            legacyCredentialKeys: ["legacy-secret": "credential-secret"]
        )
        let conversation = Conversation(
            title: "Agent conversation",
            modelId: Conversation.agentModelID(for: record.id),
            messages: []
        )
        let cardJSON = #"""
        {
          "name": "Current agent",
          "description": "Current description",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "version": "2.0",
          "capabilities": { "streaming": true },
          "securitySchemes": {
            "oauth": {
              "oauth2SecurityScheme": {
                "description": "oauth-description-secret",
                "oauth2MetadataUrl": "oauth-metadata-secret"
              }
            }
          },
          "security": [{ "oauth": ["card-scope-secret"] }],
          "defaultInputModes": ["text/plain"],
          "defaultOutputModes": ["text/plain"],
          "skills": [{ "id": "skill-1", "name": "Research", "description": "Finds information", "tags": [] }]
        }
        """#
        let card = try XCTUnwrap(try? A2AAgentCard.decode(Data(cardJSON.utf8)))

        // When
        let info = SessionInfoProjection.agent(input: AgentSessionInfoInput(
            localID: conversation.id,
            conversation: conversation,
            messages: [],
            agent: A2AAgentSummary(a2a: record),
            record: record,
            contextID: "context-id",
            taskID: "task-id",
            currentTokenUsage: nil,
            showsTokenUsage: true
        ))
        let cardSection = SessionInfoProjection.currentCardSection(card)

        // Then
        let values = rowValues(info.sections + [cardSection])
        for forbidden in [
            "header-secret", "scheme-secret", "oauth-secret", "scope-secret", "credential-secret",
            "legacy-secret", "oauth-description-secret", "oauth-metadata-secret", "card-scope-secret"
        ] {
            XCTAssertFalse(values.contains(forbidden), "Projected info contains \(forbidden)")
        }
        XCTAssertTrue(values.contains("https://agent.example.com/rpc"))
        XCTAssertTrue(values.contains("context-id"))
        XCTAssertTrue(values.contains("task-id"))
        XCTAssertTrue(values.contains("Current agent"))
        XCTAssertTrue(values.contains("Research"))
    }

    func test_modelProjection_withoutTokenPreference_hidesUsageButKeepsContextMetadata() {
        // Given
        let conversation = Conversation(
            modelId: "model",
            contextWindowTokens: 4_096,
            messages: [ChatMessage(
                role: .assistant,
                content: "hidden prompt",
                tokenUsage: TokenUsage(promptTokens: 2, completionTokens: 3, totalTokens: 5)
            )]
        )

        // When
        let info = SessionInfoProjection.model(input: ModelSessionInfoInput(
            localID: conversation.id,
            conversation: conversation,
            messages: conversation.messages,
            selectedModel: LLMModel(id: "model"),
            storedModelID: conversation.modelId,
            configuration: ChatModelConfiguration(parameters: .default, contextWindowTokens: 4_096),
            contextUsage: ContextUsage(estimatedInputTokens: 20, maxInputTokens: 4_096),
            showsTokenUsage: false,
            isPrivate: false
        ))

        // Then
        XCTAssertNil(row(info, String(localized: "Total tokens")))
        XCTAssertNil(row(info, String(localized: "Estimated context")))
        XCTAssertNotNil(row(info, String(localized: "Context window")))
        XCTAssertFalse(rowValues(info.sections).contains("hidden prompt"))
    }

    func test_currentCardProjection_boundsExternalValues() throws {
        // Given
        let longName = String(repeating: "x", count: 3_000)
        let cardJSON = #"""
        {
          "name": "\#(longName)",
          "description": "",
          "supportedInterfaces": [],
          "version": "1",
          "capabilities": {},
          "defaultInputModes": [],
          "defaultOutputModes": [],
          "skills": []
        }
        """#
        let card = try XCTUnwrap(try? A2AAgentCard.decode(Data(cardJSON.utf8)))

        // When
        let section = SessionInfoProjection.currentCardSection(card)
        let nameRow = section.rows.first { $0.label == String(localized: "Name") }

        // Then
        XCTAssertEqual(nameRow?.value.count, 2_048)
        XCTAssertTrue(nameRow?.value.hasSuffix("...") == true)
    }

    private func row(_ info: SessionInfo, _ label: String) -> SessionInfoRow? {
        info.sections.flatMap(\.rows).first { $0.label == label }
    }

    private func rowValues(_ sections: [SessionInfoSection]) -> String {
        sections.flatMap(\.rows).map(\.value).joined(separator: "\n")
    }
}
