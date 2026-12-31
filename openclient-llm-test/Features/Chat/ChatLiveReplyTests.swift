//
//  ChatLiveReplyTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Observation
import SwiftUI
import XCTest
@testable import openclient_llm

/// What a flush of streamed text draws again. The tests evaluate a view's body and ask whether anything it read has
/// changed since, which is what makes SwiftUI evaluate it again.
@MainActor
final class ChatLiveReplyTests: XCTestCase {
    // MARK: - Properties

    private let question = ChatMessage(role: .user, content: "Question")
    private let reply = ChatMessage(role: .assistant, content: "")

    private enum StateError: Error {
        case notLoaded
    }

    // MARK: - Tests — What a flush draws

    func test_flush_drawsOnlyTheLiveRowAgain() throws {
        // Given
        let viewModel = makeViewModel()
        let sut = ModelChatSession(viewModel)
        let rows = makeRows(sut)
        XCTAssertEqual(rows.map { $0.liveReply != nil }, [false, true])
        let draws = Draws()
        let bodies = Draws()
        for (index, row) in rows.enumerated() {
            draws.track("row \(index)") { _ = row.body }
        }
        bodies.track("chat") { _ = ChatView(viewModel: viewModel).body }
        bodies.track("transcript") { _ = self.makeTranscript(sut).body }
        bodies.track("shell") { self.readShell(sut) }

        // When
        stream(["Hello", " world"], into: viewModel)

        // Then
        XCTAssertEqual(draws.names, ["row 1"])
        XCTAssertEqual(bodies.names, [])
        XCTAssertEqual(viewModel.liveReply.text.content, "Hello world")

        // And a change they do show reaches them, which proves that they were being watched
        update(viewModel) { $0.isStreaming = false }
        XCTAssertEqual(Set(bodies.names), ["chat", "transcript", "shell"])
    }

    func test_flush_doesNoMoreWorkInALongerChat() {
        for count in [2, 300] {
            // Given
            let earlier = (0..<count).map { ChatMessage(role: .user, content: "Message \($0)") }
            let viewModel = makeViewModel(earlier: earlier)
            let sut = ModelChatSession(viewModel)
            _ = sut.transcriptValue
            let builds = viewModel.presentation.transcriptBuilder.buildCount

            // When
            stream((0..<20).map { "\($0) " }, into: viewModel)
            _ = sut.transcriptValue
            _ = sut.todoList

            // Then
            XCTAssertEqual(viewModel.presentation.transcriptBuilder.buildCount, builds)
        }
    }

    func test_composerChange_leavesTheTranscriptAndTheShellAlone() {
        // Given
        let viewModel = makeViewModel()
        let sut = ModelChatSession(viewModel)
        let bodies = Draws()
        bodies.track("chat") { _ = ChatView(viewModel: viewModel).body }
        bodies.track("transcript") { _ = self.makeTranscript(sut).body }
        let builds = viewModel.presentation.transcriptBuilder.buildCount

        // When
        viewModel.editComposerText("Next", for: nil)
        update(viewModel) { $0.inputText = "Next question" }
        update(viewModel) { $0.recordingDuration = 3 }
        update(viewModel) { $0.pendingAttachments = [] }

        // Then
        XCTAssertEqual(bodies.names, [])
        XCTAssertEqual(viewModel.presentation.transcriptBuilder.buildCount, builds)
    }

    // MARK: - Tests — The whole text stays readable

    func test_flush_keepsTheWholeTextInTheState() throws {
        // Given
        let viewModel = makeViewModel()

        // When
        stream(["One", " two", " three"], into: viewModel)

        // Then
        XCTAssertEqual(try loadedState(viewModel).messages.last?.content, "One two three")
        XCTAssertEqual(viewModel.liveReply.text.content, "One two three")
        XCTAssertEqual(viewModel.liveReply.revision, 3)
    }

    func test_otherChange_settlesTheStreamedText() {
        // Given
        let viewModel = makeViewModel()
        let sut = ModelChatSession(viewModel)
        stream(["One", " two"], into: viewModel)
        XCTAssertEqual(sut.transcriptValue.messages.last?.content, "")

        // When
        update(viewModel) { $0.activeToolCallIds = ["call"] }

        // Then
        XCTAssertEqual(sut.transcriptValue.messages.last?.content, "One two")
        XCTAssertEqual(viewModel.liveReply.text.content, "One two")
    }

    func test_discardedText_leavesTheLiveReply() {
        // Given
        let viewModel = makeViewModel()
        stream(["Let me look"], into: viewModel)

        // When
        update(viewModel) {
            viewModel.applyAgentEvent(.responseDiscarded, to: &$0, assistantMessageId: self.reply.id)
        }
        stream(["Found it"], into: viewModel)

        // Then
        XCTAssertEqual(viewModel.liveReply.text, ChatLiveReply.Text(content: "Found it", reasoning: nil))
    }

    func test_firstReasoning_isAnnouncedSoTheTranscriptLaysItOut() {
        // Given
        let viewModel = makeViewModel()
        let sut = ModelChatSession(viewModel)

        // When
        viewModel.applyStreamingTextUpdates([.reasoning("Hmm")], assistantMessageId: reply.id)
        let announced = sut.transcriptValue
        viewModel.applyStreamingTextUpdates([.reasoning(", yes")], assistantMessageId: reply.id)

        // Then
        XCTAssertEqual(announced.messages.last?.reasoningContent, "Hmm")
        XCTAssertEqual(sut.transcriptValue, announced)
        XCTAssertEqual(viewModel.liveReply.text.reasoning, "Hmm, yes")
    }

    func test_endOfTurn_handsTheReplyToTheTranscript() {
        // Given
        let viewModel = makeViewModel()
        let sut = ModelChatSession(viewModel)
        stream(["Done"], into: viewModel)

        // When
        update(viewModel) { $0.isStreaming = false }

        // Then
        XCTAssertNil(viewModel.liveReply.itemID)
        let row = makeRows(sut)[1]
        XCTAssertNil(row.liveReply)
        XCTAssertEqual(row.content.message.content, "Done")
        XCTAssertFalse(row.content.isStreaming)
    }

    func test_stop_keepsTextThatWasNeverAnnounced() async throws {
        // Given
        let viewModel = makeViewModel()
        stream(["Half", " an answer"], into: viewModel)

        // When
        viewModel.send(.stopStreamingTapped)

        // Then
        let state = try loadedState(viewModel)
        XCTAssertFalse(state.isStreaming)
        XCTAssertEqual(state.messages.last?.content, "Half an answer")
        XCTAssertEqual(ModelChatSession(viewModel).transcriptValue.messages.last?.content, "Half an answer")
    }

    // MARK: - Tests — Signposts

    func test_firstTokenInterval_endsOnlyOnceTextIsInTheState() {
        let paths: [(String, StreamingTextUpdate)] = [
            ("live reply", .token("Hi")), ("announced through the state", .reasoning("Hmm"))
        ]
        for (path, update) in paths {
            // Given
            let viewModel = makeViewModel()
            PerformanceSignpost.begin(.firstToken)
            defer { PerformanceSignpost.cancel(.firstToken) }

            // When / Then: a flush that adds nothing leaves it open
            viewModel.applyStreamingTextUpdates([], assistantMessageId: reply.id)
            viewModel.applyStreamingTextUpdates([update], assistantMessageId: UUID())
            XCTAssertTrue(PerformanceSignpost.isOpen(.firstToken), path)

            viewModel.applyStreamingTextUpdates([update], assistantMessageId: reply.id)
            XCTAssertFalse(PerformanceSignpost.isOpen(.firstToken), path)
        }
    }

    // MARK: - Tests — A reader who scrolls

    func test_frozenTranscript_holdsTheReplyAsItWas() {
        // Given
        let viewModel = makeViewModel()
        let sut = ModelChatSession(viewModel)
        stream(["Before"], into: viewModel)

        // When
        let frozen = sut.frozenTranscript(sut.transcriptValue)
        stream([" after"], into: viewModel)

        // Then
        let row = sut.row(for: reply, in: frozen, showsTip: false)
        XCTAssertNil(row.liveReply)
        XCTAssertEqual(row.content.message.content, "Before")
        XCTAssertEqual(viewModel.liveReply.text.content, "Before after")
    }

    // MARK: - Private

    private func makeViewModel(earlier: [ChatMessage] = []) -> ChatViewModel {
        var loadedState = ChatViewModel.LoadedState()
        loadedState.selectedModel = LLMModel(id: "gpt-4")
        loadedState.messages = earlier + [question, reply]
        loadedState.isStreaming = true
        let viewModel = ChatViewModel(
            state: .loaded(loadedState),
            saveConversationUseCase: MockSaveConversationUseCase(),
            settingsManager: MockSettingsManager()
        )
        viewModel.activeAssistantMessageId = reply.id
        return viewModel
    }

    private func stream(_ tokens: [String], into viewModel: ChatViewModel) {
        for token in tokens {
            viewModel.applyStreamingTextUpdates([.token(token)], assistantMessageId: reply.id)
        }
    }

    private func update(_ viewModel: ChatViewModel, _ change: (inout ChatViewModel.LoadedState) -> Void) {
        guard case .loaded(var loadedState) = viewModel.state else { return XCTFail("Expected loaded state") }
        change(&loadedState)
        viewModel.state = .loaded(loadedState)
    }

    private func loadedState(_ viewModel: ChatViewModel) throws -> ChatViewModel.LoadedState {
        guard case .loaded(let loadedState) = viewModel.state else {
            throw StateError.notLoaded
        }
        return loadedState
    }

    private func makeRows(_ session: ModelChatSession) -> [ChatMessageRow] {
        let value = session.transcriptValue
        return value.messages.map { session.row(for: $0, in: value, showsTip: false) }
    }

    private func makeTranscript(_ session: ModelChatSession) -> ChatTranscriptView<ModelChatSession> {
        ChatTranscriptView(
            session: session,
            scrollToItemID: .constant(nil),
            todoPanelRevision: 0,
            onCustomizationSettingsTapped: nil
        )
    }

    /// Everything the chat's toolbar, picker and menus read from a session.
    private func readShell(_ session: ModelChatSession) {
        _ = (session.chatTarget, session.navigationTitle, session.isScreenLoading, session.isStreaming)
        _ = (session.isEmptyChat, session.canTogglePrivateChat, session.isPrivateChat)
        _ = (session.availableModels, session.selectedModel, session.isAwaitingModelSelection)
        _ = (session.isPickerDisabled, session.optionsMenuActions(), session.menuExportedData)
        _ = (session.showsOptionsMenuTip, session.isRegeneratingCustomization)
        _ = (session.composerErrorText, session.todoList)
    }
}

// MARK: - Draws

/// The views whose reads have changed since they were evaluated.
private nonisolated final class Draws: @unchecked Sendable {
    private(set) var names: [String] = []

    @MainActor
    func track(_ name: String, _ read: () -> Void) {
        withObservationTracking(read) { [self] in names.append(name) }
    }
}
