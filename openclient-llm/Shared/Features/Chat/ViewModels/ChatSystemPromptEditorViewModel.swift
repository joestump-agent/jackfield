//
//  ChatSystemPromptEditorViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Holds the system prompt while it is edited, and saves it when the typing pauses or ends.
///
/// Saving a prompt writes the whole chat and reloads the history, so the chat hears about an edit
/// once per pause and not once per character.
@Observable
@MainActor
final class ChatSystemPromptEditorViewModel {
    // MARK: - Properties

    enum Event {
        case textChanged(String)
        case templateSelected(String)
        /// The chat's own prompt has this value now, from this editor or from anywhere else.
        case chatPromptChanged(String)
        /// The sheet is closing or the app is leaving the foreground.
        case editingEnded
    }

    private(set) var text: String

    /// The chat's prompt as this editor last saw or saved it.
    @ObservationIgnored private var savedText: String
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    private let saveDelay: Duration
    private let save: (String) -> Void

    // MARK: - Init

    init(text: String, saveDelay: Duration = .seconds(1), save: @escaping (String) -> Void) {
        self.text = text
        savedText = text
        self.saveDelay = saveDelay
        self.save = save
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .textChanged(let newText):
            guard newText != text else { return }
            text = newText
            scheduleSave()
        case .templateSelected(let template):
            text = template
            saveIfChanged()
        case .chatPromptChanged(let prompt):
            adopt(prompt)
        case .editingEnded:
            saveIfChanged()
        }
    }

    // MARK: - Private functions

    /// The task keeps the editor alive: the keyboard can still commit a correction after the sheet
    /// said it is closing, and that text has to be saved as well.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            saveIfChanged()
        }
    }

    private func saveIfChanged() {
        saveTask?.cancel()
        saveTask = nil
        guard text != savedText else { return }
        savedText = text
        save(text)
    }

    /// Takes over a prompt that changed outside the editor, unless there is an edit to keep.
    private func adopt(_ prompt: String) {
        guard prompt != savedText else { return }
        let hasUnsavedEdit = text != savedText
        savedText = prompt
        if !hasUnsavedEdit { text = prompt }
    }
}
