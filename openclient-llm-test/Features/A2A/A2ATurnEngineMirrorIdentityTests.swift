//
//  A2ATurnEngineMirrorIdentityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The identity of the messages the local mirror writes: a row keeps the message UUID it was
/// first written with, across writes and across a reload from the persisted conversation, and no
/// id the agent server gave is hashed into one.
@MainActor
final class A2ATurnEngineMirrorIdentityTests: XCTestCase {
    private let agent = A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let blocks: [AgentChatBlock] = [
        .userMessage(id: "message-1", text: "Hello", sentAt: Date(timeIntervalSince1970: 100)),
        .thought(id: "task-1/artifact-1/thought", text: "Weighing the options"),
        .tool(AgentChatToolRow(
            id: "task-1/artifact-1/0",
            activity: AgentToolActivity(
                id: "task-1/artifact-1/0", callID: "call-1", name: "get_weather",
                arguments: #"{"city":"Paris"}"#, response: #"{"temp":18}"#
            )
        )),
        .agentText(
            id: "task-1/artifact-1", text: "It is 18°.", isStreaming: false,
            sentAt: Date(timeIntervalSince1970: 110)
        ),
    ]

    // MARK: - Tests

    func test_mirroredMessages_yieldsTheSameUUIDs_acrossTwoPasses() {
        // Given
        let sut = makeSUT(conversation: nil)
        sut.blocks = blocks

        // When
        let first = sut.mirroredMessages()
        let second = sut.mirroredMessages()

        // Then
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        XCTAssertEqual(first.map(\.agentSourceID), [
            "message-1", "task-1/artifact-1/0/call", "task-1/artifact-1/0", "task-1/artifact-1",
        ])
        XCTAssertEqual(Set(first.map(\.id)).count, 4)
    }

    func test_mirroredMessages_yieldsTheSameUUIDs_acrossAReloadFromThePersistedConversation() async throws {
        // Given: a chat that wrote its transcript, and the conversation the store took.
        let store = MockConversationRepository()
        let writer = makeSUT(conversation: nil, store: store)
        writer.blocks = blocks
        let written = writer.mirroredMessages()
        let persisted = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"), messages: written
        )

        // When: the chat opens again on the persisted conversation and writes the same transcript.
        let reopened = makeSUT(conversation: persisted, store: store)
        reopened.blocks = blocks
        let reloaded = reopened.mirroredMessages()

        // Then
        XCTAssertEqual(reloaded, written)
        XCTAssertEqual(reloaded.map(\.timestamp), written.map(\.timestamp))
    }

    func test_chatMessageID_returnsTheUUIDTheMirrorAlreadyHolds_forAnAgentTranscriptID() {
        // Given
        let sut = makeSUT(conversation: nil)
        sut.blocks = blocks

        // When
        let before = sut.chatMessageID(forAgentTranscriptID: "task-1/artifact-1")
        let written = sut.mirroredMessages()

        // Then: the row's message is the one the id was given, before and after the write.
        XCTAssertEqual(written.last?.id, before)
        XCTAssertEqual(sut.chatMessageID(forAgentTranscriptID: "task-1/artifact-1"), before)
        XCTAssertNotEqual(sut.chatMessageID(forAgentTranscriptID: "task-2/artifact-1"), before)
    }

    func test_chatMessageID_aMessageWrittenBeforeTheFieldExisted_isNotMatchedByItsUUID() throws {
        // Given: a conversation written before `agentSourceID` existed, and a row whose id is
        // the UUID string of one of its messages.
        let legacy = ChatMessage(role: .assistant, content: "Old reply", timestamp: Date(timeIntervalSince1970: 1))
        let persisted = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"), messages: [legacy]
        )
        let sut = makeSUT(conversation: persisted)

        // Then: nothing is inferred from an old message; the row gets and keeps an id of its own.
        let given = sut.chatMessageID(forAgentTranscriptID: "task-1/artifact-1")
        XCTAssertNotEqual(given, legacy.id)
        XCTAssertEqual(sut.chatMessageID(forAgentTranscriptID: "task-1/artifact-1"), given)
    }

    func test_seedBlocksFromMirror_seedsEachRowUnderItsAgentSourceID() throws {
        // Given: a transcript the mirror wrote, read back by a chat that opens offline.
        let writer = makeSUT(conversation: nil)
        writer.blocks = blocks
        let persisted = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"),
            messages: writer.mirroredMessages()
        )
        let offline = makeSUT(conversation: persisted)

        // When
        offline.seedBlocksFromMirror()

        // Then: the rows are the ones the server's load replaces one for one, each under the id
        // its message was written from. The tool rows come before the reply that carries the
        // thinking, as the mirror writes them.
        XCTAssertEqual(Set(offline.blocks.map(\.id)), Set(blocks.map(\.id)))
        XCTAssertEqual(offline.blocks.compactMap(\.text), ["Hello", "It is 18°."])
        let toolRows = offline.blocks.compactMap { block -> AgentChatToolRow? in
            guard case .tool(let row) = block else { return nil }
            return row
        }
        guard let row = toolRows.first else {
            return XCTFail("Expected a tool row, got \(offline.blocks)")
        }
        XCTAssertEqual(row.resultID, "task-1/artifact-1/0")
        XCTAssertEqual(row.activity.response, #"{"temp":18}"#)
    }

    func test_seedBlocksFromMirror_aConversationWrittenBeforeTheFieldExisted_seedsUnderMessageUUIDs() {
        // Given
        let persisted = Conversation(
            id: UUID(), title: "", modelId: Conversation.agentModelID(for: "kagent/coder"),
            messages: [
                ChatMessage(role: .user, content: "Hello", timestamp: Date(timeIntervalSince1970: 100)),
                ChatMessage(role: .assistant, content: "It is 18°.", timestamp: Date(timeIntervalSince1970: 110)),
            ]
        )
        let sut = makeSUT(conversation: persisted)

        // When
        sut.seedBlocksFromMirror()

        // Then
        XCTAssertEqual(sut.blocks.map(\.id), persisted.messages.map { $0.id.uuidString })
    }

    func test_agentSourceID_decodesAsNilWhenAbsent_andEncodesOnlyWhenPresent() throws {
        // Given: a message written before the field, and one that carries it.
        let legacy = Data(
            #"{"id":"\#(UUID().uuidString)","role":"user","content":"Hi","timestamp":0}"#.utf8
        )
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let plain = ChatMessage(role: .user, content: "Hi", timestamp: Date(timeIntervalSince1970: 0))
        let sourced = ChatMessage(
            role: .assistant, content: "Hi", timestamp: Date(timeIntervalSince1970: 0), agentSourceID: "t/a"
        )

        // Then: absent reads as nil, and the key is written only when there is one.
        XCTAssertNil(try decoder.decode(ChatMessage.self, from: legacy).agentSourceID)
        let plainObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try encoder.encode(plain)) as? [String: Any]
        )
        XCTAssertNil(plainObject["agentSourceID"])
        let sourcedObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try encoder.encode(sourced)) as? [String: Any]
        )
        XCTAssertEqual(sourcedObject["agentSourceID"] as? String, "t/a")
    }

    // MARK: - Helpers

    private func makeSUT(
        conversation: Conversation?, store: MockConversationRepository = MockConversationRepository()
    ) -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent,
            conversation: conversation,
            a2aRepository: ScriptedA2ARepository(),
            settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: store
        )
    }
}
