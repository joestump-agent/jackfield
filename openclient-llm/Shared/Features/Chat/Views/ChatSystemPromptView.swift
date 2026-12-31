//
//  ChatSystemPromptView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

struct ChatSystemPromptView: View {
    // MARK: - Properties

    var viewModel: ChatViewModel
    @Binding var isPresented: Bool

    @Environment(\.scenePhase) private var scenePhase
    @State private var editorViewModel: ChatSystemPromptEditorViewModel
    @State private var showTemplateLibrary = false

    // MARK: - Init

    init(viewModel: ChatViewModel, isPresented: Binding<Bool>, saveDelay: Duration = .seconds(1)) {
        self.viewModel = viewModel
        _isPresented = isPresented
        _editorViewModel = State(initialValue: ChatSystemPromptEditorViewModel(
            text: Self.systemPrompt(of: viewModel) ?? "",
            saveDelay: saveDelay,
            save: { viewModel.send(.systemPromptChanged($0)) }
        ))
    }

    // MARK: - View

    var body: some View {
        Group {
            #if os(macOS)
            macOSBody
            #else
            NavigationStack {
                editor
                    .navigationTitle(String(localized: "System Prompt"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(localized: "Done")) {
                                finishEditing()
                            }
                        }
                    }
            }
            #endif
        }
        #if os(macOS)
        .frame(width: 500, height: 460)
        #endif
        .sheet(isPresented: $showTemplateLibrary) {
            PromptTemplatesView { template in
                editorViewModel.send(.templateSelected(template.content))
            }
        }
        .onChange(of: Self.systemPrompt(of: viewModel)) { _, prompt in
            if let prompt { editorViewModel.send(.chatPromptChanged(prompt)) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { editorViewModel.send(.editingEnded) }
        }
        .onDisappear { editorViewModel.send(.editingEnded) }
    }
}

// MARK: - Private

private extension ChatSystemPromptView {
    static func systemPrompt(of viewModel: ChatViewModel) -> String? {
        guard case .loaded(let loadedState) = viewModel.state else { return nil }
        return loadedState.systemPrompt
    }

    /// Saves before the sheet starts to close, so a message sent right away uses the new prompt.
    func finishEditing() {
        editorViewModel.send(.editingEnded)
        isPresented = false
    }

    #if os(macOS)
    var macOSBody: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()

                Text(String(localized: "System Prompt"))
                    .font(.headline)

                Spacer()

                Button(String(localized: "Done")) {
                    finishEditing()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            editor
        }
    }
    #endif

    @ViewBuilder
    var editor: some View {
        if case .loaded = viewModel.state {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    Text(String(localized: "Set instructions for the assistant's behavior in this conversation."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        showTemplateLibrary = true
                    } label: {
                        Label(String(localized: "Browse Library"), systemImage: "books.vertical")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal)

                TextEditor(text: Binding(
                    get: { editorViewModel.text },
                    set: { editorViewModel.send(.textChanged($0)) }
                ))
                .accessibilityLabel(String(localized: "System Prompt"))
                .font(.body)
#if os(macOS)
                .frame(minHeight: 200)
#endif
                .padding(.horizontal)
            }
            .padding(.top)
        }
    }
}

#Preview {
    ChatSystemPromptView(
        viewModel: ChatViewModel(),
        isPresented: .constant(true)
    )
}
