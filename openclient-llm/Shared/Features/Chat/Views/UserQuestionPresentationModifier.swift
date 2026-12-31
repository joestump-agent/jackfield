//
//  UserQuestionPresentationModifier.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

struct UserQuestionPresentationModifier: ViewModifier {
    let viewModel: ChatViewModel
    let compact: Bool
    let isEnabled: Bool

    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!(isEnabled && compact && pendingQuestion != nil))
            .accessibilityHidden(isEnabled && compact && pendingQuestion != nil)
            .overlay {
                if isEnabled, compact, let question = pendingQuestion {
                    compactQuestion(question)
                }
            }
            .sheet(isPresented: sheetBinding) {
                if let question = viewModel.userQuestionCoordinator.pendingQuestion {
                    sheetQuestion(question)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
#if os(iOS)
                if newPhase == .background,
                   viewModel.userQuestionCoordinator.pendingQuestion != nil {
                    viewModel.send(.stopStreamingTapped)
                }
#endif
            }
    }
}

extension View {
    func userQuestionPresentation(
        viewModel: ChatViewModel,
        compact: Bool,
        isEnabled: Bool = true
    ) -> some View {
        modifier(UserQuestionPresentationModifier(
            viewModel: viewModel,
            compact: compact,
            isEnabled: isEnabled
        ))
    }
}

private extension UserQuestionPresentationModifier {
    var pendingQuestion: UserQuestion? {
        viewModel.userQuestionCoordinator.pendingQuestion
    }

    var sheetBinding: Binding<Bool> {
        Binding(
            get: { isEnabled && !compact && pendingQuestion != nil },
            set: { _ in }
        )
    }

    func compactQuestion(_ question: UserQuestion) -> some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
            questionView(question)
                .background(.regularMaterial)
                .clipShape(.rect(cornerRadius: 16))
                .padding(10)
        }
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
    }

    func questionView(_ question: UserQuestion) -> some View {
        UserQuestionView(
            question: question,
            onSubmit: { text in
                viewModel.send(.userQuestionSubmitted(questionId: question.id, text: text))
            },
            onSubmitSelection: { values in
                viewModel.send(.userQuestionSubmitted(questionId: question.id, text: values.joined(separator: "\n")))
            },
            onDismiss: { viewModel.send(.userQuestionDismissed(questionId: question.id)) },
            onStop: { viewModel.send(.stopStreamingTapped) }
        )
    }

    @ViewBuilder
    func sheetQuestion(_ question: UserQuestion) -> some View {
        questionView(question)
            .interactiveDismissDisabled()
#if os(macOS)
            .frame(minWidth: 480, maxWidth: 480, minHeight: 360, maxHeight: 520)
#else
            .presentationDetents([.medium])
#endif
    }
}
