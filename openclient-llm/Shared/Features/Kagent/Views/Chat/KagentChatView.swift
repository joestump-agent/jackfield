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

    // MARK: - Init

    /// - parameter agent: The agent to chat with.
    /// - parameter session: An earlier session to reopen. `nil` starts a new chat.
    init(agent: KagentAgentSummary, session: KagentSessionSummary? = nil) {
        _viewModel = State(initialValue: KagentChatViewModel(agent: agent, session: session))
    }

    init(viewModel: KagentChatViewModel) {
        _viewModel = State(initialValue: viewModel)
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
                        viewModel.send(.newChatTapped)
                    } label: {
                        Label(String(localized: "New Chat"), systemImage: "square.and.pencil")
                    }
                    .disabled(viewModel.isEmpty && viewModel.session == nil && !viewModel.isTurnActive)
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

/// The transcript and the composer of a kagent chat.
struct KagentChatContent: View {
    // MARK: - Properties

    let viewModel: KagentChatViewModel

    @State private var isAtBottom = true
    @FocusState private var isInputFocused: Bool

    private var isWaitingForFirstText: Bool {
        viewModel.isTurnActive && viewModel.streamingBlockID == nil
    }

    private var feed: [KagentChatFeedItem] {
        KagentChatFeed.items(for: viewModel.blocks)
    }

    // MARK: - View

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(spacing: 0) {
                        VStack(spacing: 16) {
                            transcriptFailureView
                            if viewModel.transcript == .loading {
                                ProgressView()
                                    .tint(.secondary)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityLabel(String(localized: "Loading the conversation"))
                            }
                            feedView(feed)
                            if viewModel.isWaitingForAnswer {
                                questionRow
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 19)
                        .frame(maxWidth: 800)
                        .frame(maxWidth: .infinity)
                        // The very end of the transcript, below its padding: scrolling to the last
                        // row instead stops short of it, and the bottom anchor then lets go.
                        Color.clear
                            .frame(height: 1)
                            .id(Self.endID)
                    }
                }
                .defaultScrollAnchor(.bottom)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    Self.isAtBottom(
                        visibleMaxY: geometry.visibleRect.maxY,
                        contentHeight: geometry.contentSize.height,
                        bottomInset: geometry.contentInsets.bottom
                    )
                } action: { _, atBottom in
                    isAtBottom = atBottom
                }
                .onChange(of: viewModel.blocks) { _, _ in
                    followBottom(proxy)
                }
                .onChange(of: isWaitingForFirstText) { _, _ in
                    followBottom(proxy)
                }

                if !isAtBottom {
                    scrollToBottomButton { scrollToBottom(proxy, animated: true) }
                }
            }
        }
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

    private static let endID = "kagent.chat.end"

    /// The feed's items, activity rows close together and everything else a message apart, then
    /// the row that waits for the agent unless its thinking already says so.
    @ViewBuilder
    private func feedView(_ items: [KagentChatFeedItem]) -> some View {
        let isThinking = viewModel.isTurnActive && items.last.map { item in
            if case .thinking = item { return true }
            return false
        } == true
        if !items.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    KagentChatFeedItemView(
                        item: item,
                        showsTokenUsage: viewModel.showsTokenUsage,
                        showsDebugDetails: viewModel.showsDebugDetails,
                        isThinking: isThinking && index == items.count - 1
                    )
                    .padding(.top, index == 0 ? 0 : KagentChatFeed.spacing(after: items[index - 1], before: item))
                    .id(item.id)
                }
            }
        }
        if isWaitingForFirstText, !isThinking {
            waitingRow
        }
    }

    /// A turn read back with its session still waits on a question: the way to answer it.
    private var questionRow: some View {
        HStack(spacing: 8) {
            Label(String(localized: "The agent is waiting for your answer."), systemImage: "questionmark.bubble")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "Answer")) {
                viewModel.send(.answerTapped)
            }
            .font(.caption)
            .buttonStyle(.bordered)
        }
        .padding(.leading, 38)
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
            .frame(maxWidth: 800)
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
        .frame(maxWidth: 800)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// The way back to the latest content once the reader scrolled away from the bottom.
    private func scrollToBottomButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .glassEffect(.regular, in: .circle)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Scroll to bottom"))
        .padding(.trailing, 16)
        .padding(.bottom, 16)
    }

    /// Whether the transcript is scrolled to its end, give or take most of a line. The visible
    /// rect runs under the bars and the composer, so its end is compared with the furthest the
    /// content scrolls: its height plus the bottom inset. The container size leaves the insets
    /// out and the offset of a short transcript is pushed negative by its bottom anchor, so
    /// neither says where the end is.
    static func isAtBottom(visibleMaxY: CGFloat, contentHeight: CGFloat, bottomInset: CGFloat) -> Bool {
        visibleMaxY >= contentHeight + bottomInset - 40
    }

    /// Keeps the end in view as the transcript grows, unless the reader scrolled away from it.
    private func followBottom(_ proxy: ScrollViewProxy) {
        guard isAtBottom else { return }
        scrollToBottom(proxy)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = false) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.endID, anchor: .bottom) }
        } else {
            proxy.scrollTo(Self.endID, anchor: .bottom)
        }
    }
}
