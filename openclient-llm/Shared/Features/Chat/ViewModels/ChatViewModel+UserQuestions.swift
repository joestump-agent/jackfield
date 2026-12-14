//
//  ChatViewModel+UserQuestions.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
import Foundation

extension ChatViewModel {
    func handleUserQuestionEvent(_ event: Event) {
        switch event {
        case .userQuestionSubmitted(let questionId, let text):
            userQuestionCoordinator.submit(text: text, questionId: questionId)
        case .userQuestionDismissed(let questionId):
            userQuestionCoordinator.dismiss(questionId: questionId)
        default:
            break
        }
    }
}
