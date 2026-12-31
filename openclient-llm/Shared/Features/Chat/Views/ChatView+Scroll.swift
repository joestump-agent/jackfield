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
        ChatTranscriptView(
            session: session,
            scrollToItemID: $scrollToMessageId,
            todoPanelRevision: todoPanelRevision,
            onCustomizationSettingsTapped: onCustomizationSettingsTapped
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            sessionComposer(session)
        }
        .onAppear {
            PerformanceSignpost.end(.chatOpen)
            PerformanceSignpost.end(.launch)
        }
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
            let origin = notification.userInfo?[ChatDraftStore.originKey] as? UUID
            guard origin == nil || origin != session.modelViewModel?.draftOrigin else { return }
            session.refreshDraft(for: notification.object as? UUID)
        }
    }

    /// The composer scaffold: the menu-bar picker where there is no toolbar, over the chat's composer.
    func sessionComposer<S: ChatSession>(_ session: S) -> some View {
        VStack(spacing: 0) {
            if isMenuBarPresentation, session.capabilities.supportsModelSettings {
                targetPicker()
            }
            ChatComposerArea(
                session: session,
                showImagePicker: $showImagePicker,
                showDocumentPicker: $showDocumentPicker,
                showCameraPicker: $showCameraPicker,
                showImageFilePicker: $showImageFilePicker,
                showActions: $showActions,
                showMCPSheet: $showMCPSheet,
                showsAllTodos: $showsAllTodos,
                isFocused: $composerIsFocused,
                onTodoPanelHeightChanged: followTodoPanelHeight
            )
        }
        .frame(maxWidth: ChatTranscriptLayout.maxContentWidth)
        .frame(maxWidth: .infinity)
    }

    /// Keeps a followed bottom in view after the pinned checklist changed height. Scrolling waits for the update that
    /// changed it to be laid out, since the transcript's bottom inset is still the old one until then.
    private func followTodoPanelHeight() {
        Task { todoPanelRevision += 1 }
    }
}
