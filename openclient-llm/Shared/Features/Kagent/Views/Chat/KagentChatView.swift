//
//  KagentChatView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The chat with one kagent agent: the session's transcript, a composer, and the History sheet
/// that reopens an earlier session.
struct KagentChatView: View {
    // MARK: - Properties

    @State private var viewModel: KagentChatViewModel
    @State private var isPresentingHistory = false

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
        KagentChatContent(viewModel: viewModel, isPresentingHistory: $isPresentingHistory)
            .navigationTitle(viewModel.agent.name)
#if os(macOS)
            .navigationSubtitle(viewModel.agent.id)
#endif
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        viewModel.send(.newChatTapped)
                    } label: {
                        Label(String(localized: "New Chat"), systemImage: "square.and.pencil")
                    }
                    .disabled(viewModel.isEmpty && viewModel.session == nil && !viewModel.isTurnActive)
                    .accessibilityLabel(String(localized: "New Chat"))

                    Button {
                        viewModel.send(.historyOpened)
                        isPresentingHistory = true
                    } label: {
                        Label(String(localized: "History"), systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel(String(localized: "History"))
                }
            }
            .sheet(isPresented: $isPresentingHistory) {
                KagentChatHistoryView(
                    viewModel: viewModel,
                    isPresented: $isPresentingHistory
                )
            }
            .task { viewModel.send(.viewAppeared) }
            .onChange(of: viewModel.isSignedOut) { _, isSignedOut in
                if isSignedOut { viewModel.send(.signedOut) }
            }
    }
}

// MARK: - KagentChatContent

/// The transcript and the composer of a kagent chat.
struct KagentChatContent: View {
    // MARK: - Properties

    let viewModel: KagentChatViewModel
    @Binding var isPresentingHistory: Bool

    @State private var isAtBottom = true
    @FocusState private var isInputFocused: Bool

    private var isWaitingForFirstText: Bool {
        viewModel.isTurnActive && viewModel.streamingBlockID == nil
    }

    // MARK: - View

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(spacing: 16) {
                        transcriptFailureView
                        if viewModel.transcript == .loading {
                            ProgressView()
                                .tint(.secondary)
                                .frame(maxWidth: .infinity)
                                .accessibilityLabel(String(localized: "Loading the conversation"))
                        }
                        ForEach(viewModel.blocks) { block in
                            KagentChatBlockView(block: block, showsTokenUsage: viewModel.showsTokenUsage)
                                .id(block.id)
                        }
                        if isWaitingForFirstText {
                            waitingRow
                                .id(Self.waitingRowID)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                    .frame(maxWidth: 800)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 40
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
                    scrollToBottomButton { followBottom(proxy, animated: true) }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if viewModel.isSignedOut {
                signedOutNotice
            } else {
                KagentChatComposerView(
                    text: Binding(
                        get: { viewModel.draft },
                        set: { viewModel.send(.draftChanged($0)) }
                    ),
                    isStreaming: viewModel.isTurnActive,
                    isFocused: $isInputFocused,
                    onSend: { viewModel.send(.sendTapped) },
                    onStop: { viewModel.send(.stopTapped) }
                )
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isWaitingForFirstText)
    }

    // MARK: - Private

    private static let waitingRowID = "kagent.chat.waiting"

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
            String(localized: "Sign in to the kagent server in Settings to chat with agents."),
            systemImage: "person.crop.circle.badge.exclamationmark"
        )
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding()
            .frame(maxWidth: 800)
            .frame(maxWidth: .infinity)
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

    private func followBottom(_ proxy: ScrollViewProxy, animated: Bool = false) {
        guard isAtBottom else { return }
        let target = viewModel.blocks.last?.id ?? Self.waitingRowID
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .bottom) }
        } else {
            proxy.scrollTo(target, anchor: .bottom)
        }
    }
}
