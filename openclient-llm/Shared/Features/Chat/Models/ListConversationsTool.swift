//
//  ListConversationsTool.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct ListConversationsTool: ChatToolProtocol {
    // MARK: - Properties

    private let conversationHistoryUseCase: ConversationHistoryUseCaseProtocol

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: "list_conversations",
                description: "Lists the user's saved conversations on this device, newest first. " +
                    "Use it to find a past chat, then read it with get_conversation.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "limit": ToolParameterProperty(
                            type: "integer",
                            description: ConversationToolSupport.limitDescription
                        ),
                        "offset": ToolParameterProperty(
                            type: "integer",
                            description: "Number of conversations to skip for the next page."
                        )
                    ],
                    required: []
                )
            )
        )
    }

    // MARK: - Init

    init(conversationHistoryUseCase: ConversationHistoryUseCaseProtocol) {
        self.conversationHistoryUseCase = conversationHistoryUseCase
    }

    // MARK: - Execute

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        guard let object = ConversationToolSupport.object(from: arguments) else {
            return ToolExecutionResult(text: ConversationToolSupport.invalidArgumentsMessage)
        }
        let page = ConversationToolSupport.page(defaultLimit: ConversationHistoryUseCase.defaultLimit, in: object)
        let result = try await conversationHistoryUseCase.listConversations(limit: page.limit, offset: page.offset)
        return ToolExecutionResult(text: ConversationToolSupport.pageText(
            result, emptyMessage: "No saved conversations."
        ))
    }
}
