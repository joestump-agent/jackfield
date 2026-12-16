//
//  UserQuestionView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

struct UserQuestionView: View {
    // MARK: - Properties

    let question: UserQuestion
    var title = String(localized: "Question")
    let onSubmit: (String) -> Void
    /// Takes the answer to a question that allows several choices: the choices picked, then what
    /// was typed. Such a question is sent with Send, and never through `onSubmit`.
    var onSubmitSelection: ([String]) -> Void = { _ in }
    let onDismiss: () -> Void
    let onStop: () -> Void

    @State private var answer = ""
    /// The positions of the choices picked, when the question allows several.
    @State private var selection: Set<Int> = []
    @FocusState private var isAnswerFocused: Bool

    // MARK: - View

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        prompt
                        if !question.choices.isEmpty {
                            choices
                        }
                        if question.allowsFreeText || question.choices.isEmpty {
                            answerField
                        }
                    }
                    .padding(16)
                }
                Divider()
                footer
            }
            .navigationTitle(title)
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar { closeToolbar }
        }
        .onAppear {
            isAnswerFocused = question.choices.isEmpty
        }
        .onChange(of: answer) { _, newAnswer in
            if newAnswer.count > UserQuestionContent.maximumAnswerLength {
                answer = String(newAnswer.prefix(UserQuestionContent.maximumAnswerLength))
            }
        }
    }
}

private extension UserQuestionView {
    var trimmedAnswer: String {
        answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canSubmit: Bool {
        !trimmedAnswer.isEmpty || (question.allowsMultipleChoices && !selection.isEmpty)
    }

    var header: some View {
        Label {
            Text(String(localized: "The assistant needs your answer to continue."))
                .font(.subheadline)
        } icon: {
            Image(systemName: "questionmark.bubble")
                .foregroundStyle(Color.appAccent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.appAccent.opacity(0.1), in: .rect(cornerRadius: 12))
    }

    var prompt: some View {
        Text(question.displayPrompt)
            .font(.body)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .accessibilityLabel(String(localized: "Question"))
            .accessibilityValue(question.displayPrompt)
    }

    var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            if question.allowsMultipleChoices {
                Text(String(localized: "Choose one or more."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(question.displayChoices.enumerated()), id: \.offset) { index, choice in
                if question.allowsMultipleChoices {
                    selectableChoice(choice, at: index)
                } else {
                    Button {
                        onSubmit(choice)
                    } label: {
                        choiceLabel(choice, symbolName: "arrow.up.circle")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint(String(localized: "Sends this answer"))
                }
            }
        }
    }

    /// A choice of a question that allows several: tapping picks it, and Send sends the picks.
    func selectableChoice(_ choice: String, at index: Int) -> some View {
        let isSelected = selection.contains(index)
        return Button {
            if isSelected {
                selection.remove(index)
            } else {
                selection.insert(index)
            }
        } label: {
            choiceLabel(choice, symbolName: isSelected ? "checkmark.circle.fill" : "circle")
        }
        .buttonStyle(.bordered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(String(localized: "Adds this choice to your answer"))
    }

    func choiceLabel(_ choice: String, symbolName: String) -> some View {
        HStack {
            Text(choice)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
            Image(systemName: symbolName)
                .accessibilityHidden(true)
        }
    }

    var answerField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.choices.isEmpty
                ? String(localized: "Your Answer")
                : String(localized: "Or Type Your Own"))
                .font(.subheadline.weight(.semibold))
            TextField(String(localized: "Type your answer"), text: $answer, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.roundedBorder)
                .focused($isAnswerFocused)
        }
    }

    var footer: some View {
        HStack(spacing: 10) {
            Button(role: .destructive, action: onStop) {
                Text(String(localized: "Stop Response"))
            }
            .buttonStyle(.bordered)
            Button(String(localized: "Skip Question"), action: onDismiss)
                .buttonStyle(.bordered)
            Button(String(localized: "Send"), action: submit)
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(16)
    }

    @ToolbarContentBuilder
    var closeToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
#if os(iOS)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .accessibilityLabel(String(localized: "Skip Question"))
#else
            Button(String(localized: "Skip Question"), action: onDismiss)
#endif
        }
    }

    func submit() {
        guard canSubmit else { return }
        guard question.allowsMultipleChoices else {
            onSubmit(trimmedAnswer)
            return
        }
        let picked = question.displayChoices.enumerated().filter { selection.contains($0.offset) }.map(\.element)
        onSubmitSelection(picked + (trimmedAnswer.isEmpty ? [] : [trimmedAnswer]))
    }
}

// MARK: - Previews

#Preview("Free text - Compact") {
    UserQuestionView(
        question: UserQuestion(
            id: UUID(),
            toolCallId: "call-1",
            toolName: AskUserTool.name,
            content: UserQuestionContent(
                prompt: "Which city should I check the weather for?",
                choices: [],
                allowsFreeText: true
            )
        ),
        onSubmit: { _ in },
        onDismiss: {},
        onStop: {}
    )
}

#Preview("Several choices") {
    UserQuestionView(
        question: UserQuestion(
            id: UUID(),
            toolCallId: "call-3",
            toolName: AskUserTool.name,
            content: UserQuestionContent(
                prompt: "Which toppings would you like?",
                choices: ["Cheese", "Olives", "Basil"],
                allowsFreeText: true,
                allowsMultipleChoices: true
            )
        ),
        title: "Question 2 of 2",
        onSubmit: { _ in },
        onDismiss: {},
        onStop: {}
    )
}

#Preview("Choices with free text") {
    UserQuestionView(
        question: UserQuestion(
            id: UUID(),
            toolCallId: "call-2",
            toolName: AskUserTool.name,
            content: UserQuestionContent(
                prompt: "Which plan should the summary use?\nThe two differ in price and storage.",
                choices: ["Personal", "Family"],
                allowsFreeText: true
            )
        ),
        onSubmit: { _ in },
        onDismiss: {},
        onStop: {}
    )
}
