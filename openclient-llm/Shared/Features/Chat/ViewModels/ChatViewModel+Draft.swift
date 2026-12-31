//
//  ChatViewModel+Draft.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 29/11/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension ChatViewModel {
    struct PendingDraft {
        let text: String
        let parentRevision: Date
        /// Typed before the saved text arrived, which it goes on from instead of replacing it.
        var continuesSavedText = false
        /// The save under way for this text. A newer edit is a new value without one.
        var saveID: UUID?
    }

    // Keep individual keystrokes from invalidating the entire message list.
    var composerText: String {
        guard case .loaded(let loadedState) = state else { return "" }
        return editingText ?? loadedState.inputText
    }

    func editComposerText(_ text: String, for chatID: UUID? = nil) {
        guard !isPreparingAppHandoff, case .loaded(let loadedState) = state,
              chatID == nil || chatID == loadedState.chatID,
              text != (editingText ?? loadedState.inputText) else { return }
        editingText = text
        scheduleDraftSave(text, for: loadedState)
    }

    func commitComposerEdit() {
        guard let editingText, case .loaded(var loadedState) = state else { return }
        loadedState.inputText = editingText
        loadedState.inputRevision += 1
        self.editingText = nil
        state = .loaded(loadedState)
    }

    func scheduleDraftSave(_ text: String, for loadedState: LoadedState) {
        guard let conversation = draftConversation(in: loadedState) else { return }
        pendingDrafts[conversation.id] = PendingDraft(
            text: text, parentRevision: conversation.updatedAt,
            continuesSavedText: openingDraftID == conversation.id && !text.isEmpty
        )
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            // The composer keeps the text: committing it here would redraw the chat after every pause in typing.
            // A draft that is still loading saves this text when it arrives.
            guard let self, openingDraftID == nil else { return }
            savePendingDrafts()
        }
    }

    /// Saves what is not saved yet when the chat is left, sent, or moves to the background.
    func flushDraft() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        commitComposerEdit()
        guard !pendingDrafts.isEmpty else { return }
        savePendingDrafts()
        ChatDraftStore.holdSuspensionUntilSaved()
    }

    private func savePendingDrafts() {
        for (id, draft) in pendingDrafts where draft.saveID == nil {
            let saveID = UUID()
            pendingDrafts[id]?.saveID = saveID
            draftStore.saveInBackground(
                text: draft.text, for: id, parentRevision: draft.parentRevision,
                continuesSavedText: draft.continuesSavedText, origin: draftOrigin
            ) { [weak self] error in
                self?.finishDraftSave(saveID, for: id, error: error)
            }
        }
    }

    private func finishDraftSave(_ saveID: UUID, for id: UUID, error: Error?) {
        guard pendingDrafts[id]?.saveID == saveID else { return }
        guard error != nil else {
            pendingDrafts[id] = nil
            return
        }
        // The next save tries again.
        pendingDrafts[id]?.saveID = nil
        guard case .loaded(var loadedState) = state else { return }
        loadedState.errorMessage = String(localized: "The draft could not be saved.")
        state = .loaded(loadedState)
    }

    /// Shows the text this chat has not saved yet. `loadDraft()` brings the saved text.
    func restoreDraft(in loadedState: inout LoadedState) {
        guard let id = draftConversation(in: loadedState)?.id else { return }
        loadedState.inputText = pendingDrafts[id]?.text ?? ""
    }

    /// Loads the saved draft of a chat that was just opened.
    func loadDraft() {
        draftLoadTask?.cancel()
        openingDraftID = nil
        loadStoredDraft(isOpening: true)
    }

    func refreshDraft(for changedId: UUID? = nil) {
        guard case .loaded(let loadedState) = state, let id = draftConversation(in: loadedState)?.id,
              changedId == nil || changedId == id else { return }
        loadStoredDraft(isOpening: false)
    }

    private func loadStoredDraft(isOpening: Bool) {
        guard case .loaded(let loadedState) = state, let id = draftConversation(in: loadedState)?.id,
              pendingDrafts[id] == nil else { return }
        let previousText = composerText
        if isOpening { openingDraftID = id }
        draftLoadTask = Task { [weak self, draftStore] in
            do {
                let text = try await draftStore.recordInBackground(for: id)?.text ?? ""
                guard !Task.isCancelled, let self else { return }
                if isOpening { openingDraftID = nil }
                showStoredDraft(text, for: id, replacing: previousText, isOpening: isOpening)
            } catch {
                guard !Task.isCancelled, let self else { return }
                if isOpening { openingDraftID = nil }
                savePendingDrafts()
                guard case .loaded(var current) = state,
                      current.conversation?.id == id else { return }
                current.errorMessage = String(localized: "The draft could not be loaded.")
                state = .loaded(current)
            }
        }
    }

    private func showStoredDraft(_ text: String, for id: UUID, replacing previousText: String, isOpening: Bool) {
        guard case .loaded(var loadedState) = state, draftConversation(in: loadedState)?.id == id else { return }
        if let pending = pendingDrafts[id] {
            // Typing that began before the saved text arrived goes on from it rather than replacing it.
            if isOpening, !text.isEmpty, pending.continuesSavedText { editComposerText(text + pending.text) }
            savePendingDrafts()
            return
        }
        guard composerText == previousText, text != previousText else { return }
        editingText = nil
        loadedState.inputText = text
        loadedState.inputRevision += 1
        state = .loaded(loadedState)
    }

    func draftConversation(in loadedState: LoadedState) -> Conversation? {
        // New Chat may allocate an ID before the first message is sent.
        guard !isPrivateChat, !loadedState.messages.isEmpty else { return nil }
        return loadedState.conversation
    }
}
