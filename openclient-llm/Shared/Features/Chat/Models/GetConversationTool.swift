//
//  GetConversationTool.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct GetConversationTool: ChatToolProtocol {
    // MARK: - Properties

    private let conversationHistoryUseCase: ConversationHistoryUseCaseProtocol

    var definition: ToolDefinition {
        ToolDefinition(
            type: "function",
            function: ToolFunctionDefinition(
                name: "get_conversation",
                description: "Reads the user and assistant messages of one saved conversation on this device. " +
                    "Take the conversation ID from list_conversations or search_conversations.",
                parameters: ToolParameters(
                    type: "object",
                    properties: [
                        "conversation_id": ToolParameterProperty(
                            type: "string",
                            description: "The UUID of the conversation to read."
                        ),
                        "offset": ToolParameterProperty(
                            type: "integer",
                            description: "Number of messages to skip, oldest first, for the next page."
                        ),
                        "limit": ToolParameterProperty(
                            type: "integer",
                            description: ConversationToolSupport.limitDescription
                        )
                    ],
                    required: ["conversation_id"]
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
        guard let object = ConversationToolSupport.object(from: arguments),
              let conversationID = ConversationToolSupport.conversationID(in: object) else {
            return ToolExecutionResult(text: ConversationToolSupport.invalidArgumentsMessage)
        }
        let page = ConversationToolSupport.page(defaultLimit: ConversationHistoryUseCase.defaultLimit, in: object)
        guard let result = try await conversationHistoryUseCase.messages(
            conversationID: conversationID, limit: page.limit, offset: page.offset
        ) else {
            return ToolExecutionResult(text: "No saved conversation has that ID. List or search conversations first.")
        }
        return ToolExecutionResult(text: ConversationToolSupport.messagesText(result))
    }
}
