//
//  AgentStreamUseCase+UserQuestions.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension AgentStreamUseCase {
    /// Presents the round's question tools before any call executes, with the time budget paused like an approval.
    func answerUserQuestions(
        _ invocations: [ToolRegistry.AuthorizedInvocation],
        context: AgentLoopContext
    ) async throws -> [ToolRegistry.AuthorizedInvocation] {
        guard invocations.contains(where: context.toolRegistry.isUserQuestion) else { return invocations }
        await context.timeoutController.pause()
        // The live round shows the call as waiting while the question is on screen.
        for invocation in invocations where context.toolRegistry.isUserQuestion(invocation) {
            context.continuation.yield(.toolCallStarted(invocation.toolCall))
        }
        do {
            let answered = try await context.toolRegistry.answerUserQuestions(
                invocations,
                responder: context.userQuestionResponder,
                allowance: context.userQuestionAllowance
            )
            try Task.checkCancellation()
            guard context.isConfigurationCurrent() else { throw AgentStreamError.configurationChanged }
            await context.timeoutController.resume()
            return answered
        } catch {
            await context.timeoutController.cancel()
            throw error
        }
    }
}
