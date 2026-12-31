//
//  ModelChatOwnerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ModelChatOwnerTests: XCTestCase {
    // MARK: - Properties

    private var requests: [ModelChatOwner.Request] = []
    private var draftStore: ChatDraftStore!
    private var sut: ModelChatOwner!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        requests = []
        draftStore = try makeTemporaryChatDraftStore()
        sut = ModelChatOwner(makeChat: { [unowned self] request in
            requests.append(request)
            return ChatViewModel(
                conversation: request.conversation, draftStore: draftStore, settingsManager: MockSettingsManager()
            )
        })
    }

    override func tearDown() async throws {
        sut = nil
        draftStore = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_chat_sameOpening_isMadeOnce() {
        // Given
        let conversation = Conversation(modelId: "gpt-5")

        // When
        let first = open(conversation)
        var renamed = conversation
        renamed.title = "Renamed"
        let second = open(renamed)

        // Then
        XCTAssertTrue(first === second)
        XCTAssertEqual(requests.map(\.conversation), [conversation])
    }

    func test_chat_reopenedAfterAnotherChat_isMadeFromTheConversationGivenThen() {
        // Given
        let conversation = Conversation(modelId: "gpt-5")
        let first = open(conversation)
        _ = open(nil)

        // When
        var renamed = conversation
        renamed.title = "Renamed"
        let reopened = open(renamed)

        // Then
        XCTAssertFalse(first === reopened)
        XCTAssertEqual(requests.map(\.conversation), [conversation, nil, renamed])
    }

    func test_chat_otherLayout_isAnotherChat() {
        // Given
        let conversation = Conversation(modelId: "gpt-5")

        // Then
        XCTAssertFalse(open(conversation, isCompact: true) === open(conversation, isCompact: false))
    }

    func test_release_letsTheChatGo() {
        // Given
        let conversation = Conversation(modelId: "gpt-5")
        weak let chat = open(conversation)

        // When
        sut.release()

        // Then
        XCTAssertNil(chat)
        _ = open(conversation)
        XCTAssertEqual(requests.count, 2)
    }
}

// MARK: - Private

private extension ModelChatOwnerTests {
    func open(_ conversation: Conversation?, isCompact: Bool = true) -> ModelChatSession {
        sut.chat(
            for: .init(conversationID: conversation?.id, isCompact: isCompact),
            .init(conversation: conversation, initialFolderID: nil, isPrivateChat: conversation == nil)
        )
    }
}
