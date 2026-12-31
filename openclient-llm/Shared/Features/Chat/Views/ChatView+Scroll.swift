//
//  ChatView+Scroll.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Combine
import SwiftUI
import TipKit

// MARK: - Screen scaffolding

/// The loaded chat: the shared transcript scroll view over the session's transcript, with the
/// session's composer under it.
extension ChatView {
    func sessionLoadedView<S: ChatSession>(_ session: S) -> some View {
        ChatTranscriptScrollView(
            value: session.transcriptValue,
            snapshot: session.scrollSnapshot,
            scrollToItemID: $scrollToMessageId,
            renderedRevision: session.renderedMessageRevision + todoPanelRevision,
            visibleDate: { value, visibleIDs in session.visibleDate(in: value, visibleIDs: visibleIDs) },
            refreshFrozen: { frozen, live in session.refreshFrozenTranscript(frozen: frozen, live: live) },
            content: { value in
                session.transcriptContent(
                    value,
                    onCustomizationSettingsTapped: onCustomizationSettingsTapped
                )
            }
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            sessionComposer(session)
        }
        .onAppear {
            PerformanceSignpost.end(.chatOpen)
            PerformanceSignpost.end(.launch)
        }
        .onChange(of: session.todoList?.items.count) { followTodoPanelHeight() }
        .modifier(ChatDropModifier(onItems: { items in
            AppTips.chatAttachments.invalidate(reason: .actionPerformed)
            session.modelViewModel?.send(.itemsDropped(items))
        }))
        .alert(
            String(localized: "Allow remote processing?"),
            isPresented: Binding(get: { pendingModelSwitch != nil }, set: { if !$0 { pendingModelSwitch = nil } }),
            presenting: pendingModelSwitch
        ) { pending in
            Button(String(localized: "Continue")) { confirmModelSwitch(pending) }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { _ in
            Text("Future messages may send earlier messages and attachments to the server.")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session.flushDraftIfNeeded() }
            switch phase {
            case .active: session.screenBecameActive()
            case .background: session.screenEnteredBackground()
            default: break
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .chatDraftsDidChange).receive(on: DispatchQueue.main)
        ) { notification in
            session.refreshDraft(for: notification.object as? UUID)
        }
    }

    /// The composer scaffold: the menu-bar picker where there is no toolbar, the chat's error
    /// banner, and either the notice that takes the composer's place or the session's controls.
    @ViewBuilder
    func sessionComposer<S: ChatSession>(_ session: S) -> some View {
        VStack(spacing: 0) {
            if isMenuBarPresentation, session.capabilities.supportsModelSettings {
                targetPicker()
            }
            if let errorText = session.composerErrorText {
                errorBanner(errorText)
            }
            if let todoList = session.todoList {
                ChatTodoPanelView(
                    list: todoList,
                    isActive: session.isStreaming,
                    isExpanded: $showsAllTodos,
                    onHeightSettled: followTodoPanelHeight
                )
            }
            if let notice = session.composerNotice {
                composerNoticeView(notice)
            } else {
                session.composerControls(
                    showImagePicker: $showImagePicker,
                    showDocumentPicker: $showDocumentPicker,
                    showCameraPicker: $showCameraPicker,
                    showImageFilePicker: $showImageFilePicker,
                    showActions: $showActions,
                    showMCPSheet: $showMCPSheet,
                    isFocused: $composerIsFocused
                )
            }
        }
        .frame(maxWidth: ChatTranscriptLayout.maxContentWidth)
        .frame(maxWidth: .infinity)
    }

    /// Keeps a followed bottom in view after the pinned checklist changed height. Scrolling waits for the update that
    /// changed it to be laid out, since the transcript's bottom inset is still the old one until then.
    private func followTodoPanelHeight() {
        Task { todoPanelRevision += 1 }
    }

    /// A notice that takes the composer's place when the chat cannot offer one.
    @ViewBuilder
    func composerNoticeView(_ notice: ChatComposerNotice) -> some View {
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
