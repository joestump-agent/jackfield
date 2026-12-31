//
//  ChatPresentation.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// What a model chat's screen draws, in parts that are observed on their own: the transcript, the title area with its
/// menus, and the pinned checklist. The view model's state is one value, so a view that read it would be drawn again
/// for every change in it, such as each tick of a recording; a part here changes only when what it shows does.
@Observable
final class ChatPresentation {
    // MARK: - Properties

    private(set) var screen = ChatScreenState()
    private(set) var transcript = ChatMessageListState(loadedState: ChatViewModel.LoadedState())
    private(set) var todoList: ChatTodoList?
    @ObservationIgnored let transcriptBuilder = ChatTranscriptBuilder()

    // MARK: - Updates

    /// Takes over a new settled state. Streamed text does not come through here; see `ChatLiveReply`.
    func update(from state: ChatViewModel.State, activeID: UUID?) {
        let loadedState: ChatViewModel.LoadedState
        switch state {
        case .loading:
            loadedState = ChatViewModel.LoadedState()
            set(\.screen, ChatScreenState())
        case .loaded(let state):
            loadedState = state
            set(\.screen, ChatScreenState(loadedState: state))
        }
        set(\.transcript, ChatMessageListState(
            loadedState: loadedState, activeID: activeID, builder: transcriptBuilder
        ))
        set(\.todoList, transcriptBuilder.todoList(for: loadedState))
    }

    private func set<Value: Equatable>(_ part: ReferenceWritableKeyPath<ChatPresentation, Value>, _ value: Value) {
        guard self[keyPath: part] != value else { return }
        self[keyPath: part] = value
    }
}

// MARK: - ChatScreenState

/// What a model chat's title area, menus and picker show. None of it depends on the text of a message, beyond the
/// first one, which names a chat without a title.
struct ChatScreenState: Equatable {
    // MARK: - Properties

    let isLoading: Bool
    let title: String
    let selectedModel: LLMModel?
    let availableModels: [LLMModel]
    let isAwaitingModelSelection: Bool
    let isPickerDisabled: Bool
    let isEmpty: Bool
    let isStreaming: Bool
    let hasConversation: Bool
    let hasAttachments: Bool
    let exportedData: Data?

    // MARK: - Init

    /// The screen of a chat that is still loading.
    init() {
        isLoading = true
        title = ""
        selectedModel = nil
        availableModels = []
        isAwaitingModelSelection = false
        isPickerDisabled = true
        isEmpty = true
        isStreaming = false
        hasConversation = false
        hasAttachments = false
        exportedData = nil
    }

    init(loadedState: ChatViewModel.LoadedState) {
        isLoading = false
        title = Self.title(of: loadedState)
        selectedModel = loadedState.selectedModel
        availableModels = loadedState.availableModels
        isAwaitingModelSelection = loadedState.awaitingModelSelection
        isPickerDisabled = !loadedState.messages.isEmpty || loadedState.isStreaming || loadedState.isRecording
            || loadedState.isStartingRecording || loadedState.isTranscribing
        isEmpty = loadedState.messages.isEmpty
        isStreaming = loadedState.isStreaming
        hasConversation = loadedState.conversation != nil
        hasAttachments = loadedState.messages.contains { !$0.attachments.isEmpty }
        exportedData = loadedState.exportedData
    }

    private static func title(of loadedState: ChatViewModel.LoadedState) -> String {
        if let title = loadedState.conversation?.title, !title.isEmpty { return title }
        guard let firstUserMessage = loadedState.messages.first(where: { $0.role == .user }) else { return "" }
        return String(firstUserMessage.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
    }
}
