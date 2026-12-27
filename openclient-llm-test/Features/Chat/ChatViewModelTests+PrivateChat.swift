//
//  ChatViewModelTests+PrivateChat.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

// MARK: - Tests - Private Chat

@MainActor
extension ChatViewModelTests {
    func test_send_attachmentAdded_inPrivateChat_keepsDataInMemory() async throws {
        // Given
        let data = Data([0xFF, 0xD8])
        sut = ChatViewModel(
            isPrivateChat: true,
            state: .loaded(.init()),
            prepareImageAttachmentUseCase: mockPrepareImageAttachment,
            attachmentRepository: mockAttachmentRepository,
            saveConversationUseCase: mockSaveConversation
        )

        // When
        sut.send(.attachmentAdded(data: data, fileName: "private.jpg", type: .image))
        try await Task.sleep(for: .milliseconds(50))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.pendingAttachments.first?.transientData, data)
        XCTAssertTrue(mockAttachmentRepository.savedAttachments.isEmpty)
    }

    func test_send_sendTapped_inPrivateChat_doesNotCreateOrSaveConversation() {
        // Given
        let model = LLMModel(id: "gpt-4")
        sut = ChatViewModel(
            initialFolderID: UUID(),
            isPrivateChat: true,
            state: .loaded(.init(selectedModel: model)),
            streamMessageUseCase: mockStreamMessage,
            saveConversationUseCase: mockSaveConversation,
            streamingBackgroundUseCase: mockStreamingBackground,
            notifyStreamingCompletedUseCase: mockNotifyStreamingCompleted
        )
        sut.send(.inputChanged("Keep this private"))

        // When
        sut.send(.sendTapped)

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertNil(loadedState.conversation)
        XCTAssertEqual(mockSaveConversation.executeCallCount, 0)
    }

    // MARK: - Tests - The private toggle

    func test_setPrivateChat_beforeTheFirstMessage_togglesTheState() {
        // Given
        let model = LLMModel(id: "gpt-4")
        sut = ChatViewModel(
            isPrivateChat: false,
            state: .loaded(.init(selectedModel: model)),
            streamMessageUseCase: mockStreamMessage,
            saveConversationUseCase: mockSaveConversation,
            streamingBackgroundUseCase: mockStreamingBackground,
            notifyStreamingCompletedUseCase: mockNotifyStreamingCompleted
        )
        XCTAssertFalse(sut.isPrivateChat)

        // When
        sut.setPrivateChat(true)

        // Then: the toggle stays available while the chat is still empty.
        XCTAssertTrue(sut.isPrivateChat)
        XCTAssertTrue(sut.canTogglePrivateChat)

        // When: backing out before the first message is still allowed.
        sut.setPrivateChat(false)

        // Then
        XCTAssertFalse(sut.isPrivateChat)
    }

    func test_setPrivateChat_turningItOn_forgetsTheFolder_andTurningItOff_restoresIt() {
        // Given
        let folderID = UUID()
        sut = ChatViewModel(
            initialFolderID: folderID,
            isPrivateChat: false,
            state: .loaded(.init()),
            streamMessageUseCase: mockStreamMessage,
            saveConversationUseCase: mockSaveConversation,
            streamingBackgroundUseCase: mockStreamingBackground,
            notifyStreamingCompletedUseCase: mockNotifyStreamingCompleted
        )

        // When
        sut.setPrivateChat(true)

        // Then: a chat turned private is filed nowhere, as one started private is.
        XCTAssertNil(sut.initialFolderID)

        // When
        sut.setPrivateChat(false)

        // Then
        XCTAssertEqual(sut.initialFolderID, folderID)
    }

    func test_canTogglePrivateChat_afterTheFirstMessage_locks() async throws {
        // Given
        let model = LLMModel(id: "gpt-4")
        mockStreamMessage.chunks = [.token("Hello")]
        sut = ChatViewModel(
            isPrivateChat: false,
            state: .loaded(.init(selectedModel: model)),
            streamMessageUseCase: mockStreamMessage,
            saveConversationUseCase: mockSaveConversation,
            streamingBackgroundUseCase: mockStreamingBackground,
            notifyStreamingCompletedUseCase: mockNotifyStreamingCompleted
        )
        sut.send(.inputChanged("Hi"))
        sut.send(.sendTapped)
        try await Task.sleep(for: .milliseconds(200))

        // Then: the first message decided what the chat is, and the toggle follows that.
        XCTAssertFalse(sut.canTogglePrivateChat)

        // When
        sut.setPrivateChat(true)

        // Then
        XCTAssertFalse(sut.isPrivateChat)
    }

    func test_send_sendTapped_afterTurningPrivateOn_savesNothing() async throws {
        // Given
        let model = LLMModel(id: "gpt-4")
        mockStreamMessage.chunks = [.token("Hello")]
        sut = ChatViewModel(
            isPrivateChat: false,
            state: .loaded(.init(selectedModel: model)),
            streamMessageUseCase: mockStreamMessage,
            saveConversationUseCase: mockSaveConversation,
            streamingBackgroundUseCase: mockStreamingBackground,
            notifyStreamingCompletedUseCase: mockNotifyStreamingCompleted
        )
        sut.setPrivateChat(true)
        sut.send(.inputChanged("Keep this private"))

        // When
        sut.send(.sendTapped)
        try await Task.sleep(for: .milliseconds(200))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertNil(loadedState.conversation)
        XCTAssertEqual(mockSaveConversation.executeCallCount, 0)
    }
}
