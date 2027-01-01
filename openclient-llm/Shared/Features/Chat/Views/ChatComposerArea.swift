//
//  ChatComposerArea.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// What sits under the transcript: the chat's error banner, the pinned checklist, and either the notice that takes the
/// composer's place or the session's controls. A view of its own, so what the composer shows does not draw the
/// transcript or the toolbar again.
struct ChatComposerArea<Session: ChatSession>: View {
    // MARK: - Properties

    let session: Session
    @Binding var showImagePicker: Bool
    @Binding var showDocumentPicker: Bool
    @Binding var showCameraPicker: Bool
    @Binding var showImageFilePicker: Bool
    @Binding var showActions: Bool
    @Binding var showMCPSheet: Bool
    @Binding var showsAllTodos: Bool
    var isFocused: FocusState<Bool>.Binding
    /// The pinned checklist appeared, went, or settled at another height.
    let onTodoPanelHeightChanged: () -> Void

    // MARK: - View

    var body: some View {
        VStack(spacing: 4) {
            if let errorText = session.composerErrorText {
                errorBanner(errorText)
            }
            if let todoList = session.todoList {
                ChatTodoPanelView(
                    list: todoList,
                    isActive: session.isStreaming,
                    isExpanded: $showsAllTodos,
                    onHeightSettled: onTodoPanelHeightChanged
                )
            }
            if let notice = session.composerNotice {
                noticeView(notice)
            } else {
                session.composerControls(
                    showImagePicker: $showImagePicker,
                    showDocumentPicker: $showDocumentPicker,
                    showCameraPicker: $showCameraPicker,
                    showImageFilePicker: $showImageFilePicker,
                    showActions: $showActions,
                    showMCPSheet: $showMCPSheet,
                    isFocused: isFocused
                )
            }
        }
        .onChange(of: session.todoList?.items.count) { onTodoPanelHeightChanged() }
    }

    // MARK: - Private

    /// A notice that takes the composer's place when the chat cannot offer one.
    private func noticeView(_ notice: ChatComposerNotice) -> some View {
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
