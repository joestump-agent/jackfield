//
//  KagentChatView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The chat with one kagent agent: the session's transcript and a composer. The agent's chat
/// list opens it, on a session to reopen or on none for a new chat.
struct KagentChatView: View {
    // MARK: - Properties

    @State private var viewModel: KagentChatViewModel

    /// Starts another chat with the agent while this one is open, which the chat list that
    /// opened this one answers by opening the agent's unsaved chat over it. `nil` empties this
    /// chat in place, which is what a chat on its own, as a preview's is, has to do.
    private let onNewChat: (() -> Void)?

    // MARK: - Init

    /// - parameter agent: The agent to chat with.
    /// - parameter session: An earlier session to reopen. `nil` starts a new chat.
    init(agent: KagentAgentSummary, session: KagentSessionSummary? = nil) {
        _viewModel = State(initialValue: KagentChatViewModel(agent: agent, session: session))
        onNewChat = nil
    }

    init(viewModel: KagentChatViewModel, onNewChat: (() -> Void)? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.onNewChat = onNewChat
    }

    // MARK: - View

    var body: some View {
        KagentChatContent(viewModel: viewModel)
            .navigationTitle(viewModel.agent.name)
#if os(macOS)
            .navigationSubtitle(viewModel.agent.id)
#endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if let onNewChat { onNewChat() } else { viewModel.send(.newChatTapped) }
                    } label: {
                        Label(String(localized: "New Chat"), systemImage: "square.and.pencil")
                    }
                    .disabled(isNewChatDisabled)
                    .accessibilityLabel(String(localized: "New Chat"))
                }
            }
            .sheet(isPresented: isPresentingQuestion) {
                if let question = viewModel.currentQuestion {
                    questionView(question)
                }
            }
            .task { viewModel.send(.viewAppeared) }
            .onChange(of: viewModel.isSignedOut) { _, isSignedOut in
                if isSignedOut { viewModel.send(.signedOut) }
            }
    }
}

// MARK: - Questions

private extension KagentChatView {
    /// Whether New Chat has something to do. A chat kept by the Agents tab is one of a session,
    /// and New Chat opens the agent's unsaved chat over it, which only makes sense while this
    /// chat has a session to leave; a chat on its own is emptied in place, and an empty one has
    /// nothing to empty.
    var isNewChatDisabled: Bool {
        if onNewChat != nil { return viewModel.session == nil }
        return viewModel.isEmpty && viewModel.session == nil && !viewModel.isTurnActive
    }

    /// The regular chat's question sheet. It stays up until the user answers, skips, or stops.
    var isPresentingQuestion: Binding<Bool> {
        Binding(
            get: { viewModel.isQuestionPresented && viewModel.currentQuestion != nil },
            set: { _ in }
        )
    }

    var questionTitle: String {
        guard let progress = viewModel.questionProgress else { return String(localized: "Question") }
        return String(localized: "Question \(progress.number) of \(progress.count)")
    }

    func questionView(_ question: UserQuestion) -> some View {
        UserQuestionView(
            question: question,
            title: questionTitle,
            onSubmit: { viewModel.send(.submitted([$0])) },
            onSubmitSelection: { viewModel.send(.submitted($0)) },
            onDismiss: { viewModel.send(.skipped) },
            onStop: { viewModel.send(.stopTapped) }
        )
        // Each question of a request starts with an empty answer.
        .id(question.id)
        .interactiveDismissDisabled()
#if os(macOS)
        .frame(minWidth: 480, maxWidth: 480, minHeight: 360, maxHeight: 520)
#else
        .presentationDetents([.medium, .large])
#endif
    }
}

// MARK: - KagentChatContent

/// The transcript and the composer of a kagent chat. The transcript is the shared chat transcript, fed by the kagent
/// adapter `KagentChatFeed.transcriptItems`.
struct KagentChatContent: View {
    // MARK: - Properties

    let viewModel: KagentChatViewModel

    @State private var scrollToItemID: String?
    @FocusState private var isInputFocused: Bool

    private var isWaitingForFirstText: Bool {
        viewModel.isTurnActive && viewModel.streamingBlockID == nil
    }

    // MARK: - View

    var body: some View {
        ChatTranscriptScrollView(
            value: KagentChatFeed.transcriptItems(
                for: viewModel.blocks,
                isTurnActive: viewModel.isTurnActive,
                showsDebugDetails: viewModel.showsDebugDetails
            ),
            snapshot: viewModel.scrollSnapshot,
            scrollToItemID: $scrollToItemID,
            visibleDate: { items, visibleIDs in KagentChatFeed.visibleDate(in: items, visibleIDs: visibleIDs) },
            content: { items in
                VStack(spacing: ChatTranscriptLayout.messageSpacing) {
                    transcriptFailureView
                    if viewModel.transcript == .loading {
                        ProgressView()
                            .tint(.secondary)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(String(localized: "Loading the conversation"))
                    }
                    if !items.isEmpty {
                        ChatTranscriptList(items: items) { _, message in
                            switch message {
                            case .block(let block, let reasoning):
                                KagentChatBlockView(
                                    block: block, reasoning: reasoning, showsTokenUsage: viewModel.showsTokenUsage
                                )
                            case .checkpoint(let checkpoint, let reasoning):
                                KagentChatCheckpointView(
                                    checkpoint: checkpoint, reasoning: reasoning,
                                    showsTokenUsage: viewModel.showsTokenUsage
                                )
                            }
                        }
                    }
                    if isWaitingForFirstText, !endsWithActiveThinking(items) {
                        waitingRow
                    }
                    if viewModel.isWaitingForAnswer {
                        questionRow
                    }
                }
                .chatTranscriptColumn()
            }
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if viewModel.isSignedOut {
                signedOutNotice
            } else if let notice = viewModel.sessionLifecycleNotice {
                sessionLifecycleNotice(notice)
            } else {
                KagentChatComposerView(
                    text: Binding(
                        get: { viewModel.draft },
                        set: { viewModel.send(.draftChanged($0)) }
                    ),
                    // A turn that waits for an answer is not over: Stop ends it.
                    isStreaming: viewModel.isTurnActive || viewModel.isWaitingForAnswer,
                    isFocused: $isInputFocused,
                    onSend: { viewModel.send(.sendTapped) },
                    onStop: { viewModel.send(.stopTapped) }
                )
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isWaitingForFirstText)
    }

    // MARK: - Private

    /// Whether the feed ends with thinking still under way, which already says the agent is at work.
    private func endsWithActiveThinking(_ items: [ChatTranscriptItem<KagentChatMessage>]) -> Bool {
        if case .thinking(_, _, true)? = items.last { return true }
        return false
    }

    /// A turn read back with its session still waits on a question: the way to answer it. A
    /// session that refuses messages offers none, since the server would refuse the answer too.
    private var questionRow: some View {
        HStack(spacing: 8) {
            Label(String(localized: "The agent is waiting for your answer."), systemImage: "questionmark.bubble")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !viewModel.sessionRefusesMessages {
                Button(String(localized: "Answer")) {
                    viewModel.send(.answerTapped)
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
        }
        .padding(.leading, ChatTranscriptLayout.avatarInset)
    }

    private var waitingRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 14))
                .foregroundStyle(Color.appAccent)
                .frame(width: 28, height: 28)
                .glassEffect(.regular, in: .circle)
            if viewModel.phase == .cancelling {
                Label(String(localized: "Stopping..."), systemImage: "stop.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(String(localized: "Thinking..."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 28, alignment: .center)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(viewModel.phase == .cancelling
            ? String(localized: "Stopping the agent")
            : String(localized: "Waiting for the agent"))
    }

    @ViewBuilder
    private var transcriptFailureView: some View {
        if case .failed(let message) = viewModel.transcript {
            HStack(spacing: 8) {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(String(localized: "Retry")) {
                    viewModel.send(.transcriptRetryTapped)
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
        }
    }

    private var signedOutNotice: some View {
        Label(
            String(localized: "Sign in to the kagent server in Settings > Agents to chat with agents."),
            systemImage: "person.crop.circle.badge.exclamationmark"
        )
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding()
            .frame(maxWidth: ChatTranscriptLayout.maxContentWidth)
            .frame(maxWidth: .infinity)
    }

    /// A session that will not take a message says so where its composer was, so the chat offers
    /// no send the server would reject. The failure reason is the server's own text: bounded,
    /// plain, selectable, and never markup.
    private func sessionLifecycleNotice(_ notice: KagentSessionLifecycleNotice) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(notice.text, systemImage: notice.symbolName)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let reason = notice.failureReason {
                Text(verbatim: reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding()
        .frame(maxWidth: ChatTranscriptLayout.maxContentWidth)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
