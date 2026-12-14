//
//  SearchConversationsTool.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct SearchConversationsTool: ChatToolProtocol {
    // MARK: - Properties

    private let conversationHistoryUseCase: ConversationHistoryUseCaseProtocol

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: "search_conversations",
                description: "Searches the titles and messages of the user's saved conversations on this device. " +
                    "Use it when the user refers to something discussed in an earlier chat.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "query": ToolParameterProperty(
                            type: "string",
                            description: "The words to look for in conversation titles and messages."
                        ),
                        "limit": ToolParameterProperty(
                            type: "integer",
                            description: ConversationToolSupport.limitDescription
                        ),
                        "offset": ToolParameterProperty(
                            type: "integer",
                            description: "Number of matches to skip for the next page."
                        )
                    ],
                    required: ["query"]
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
        guard let query = object["query"]?.text, !query.isEmpty else {
            return ToolExecutionResult(text: "No search query was provided. Ask the user what to look for.")
        }
        let page = ConversationToolSupport.page(defaultLimit: ConversationHistoryUseCase.defaultLimit, in: object)
        let result = try await conversationHistoryUseCase.searchConversations(
            query: query, limit: page.limit, offset: page.offset
        )
        return ToolExecutionResult(text: ConversationToolSupport.pageText(
            result, emptyMessage: "No saved conversation mentions that."
        ))
    }
}
