//
//  AgentToolContext.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - AgentToolContext

nonisolated struct AgentToolContext: Sendable {
    let toolRegistry: ToolRegistry
    let additionalExecutionTime: Duration
    let isConfigurationCurrent: @MainActor @Sendable () -> Bool
    let userQuestionResponder: (any UserQuestionResponding)?

    init(
        toolRegistry: ToolRegistry,
        additionalExecutionTime: Duration = .zero,
        isConfigurationCurrent: @escaping @MainActor @Sendable () -> Bool = { true },
        userQuestionResponder: (any UserQuestionResponding)? = nil
    ) {
        self.toolRegistry = toolRegistry
        self.additionalExecutionTime = additionalExecutionTime
        self.isConfigurationCurrent = isConfigurationCurrent
        self.userQuestionResponder = userQuestionResponder
    }
}
