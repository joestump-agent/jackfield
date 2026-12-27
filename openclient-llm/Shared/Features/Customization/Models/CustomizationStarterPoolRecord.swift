//
//  CustomizationStarterPoolRecord.swift
//  openclient-llm
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization Starter Pool Record
//
// The persisted starter-pool cache record: keyed per context (one per A2A agent by local id,
// and one for model chats). Holds the generated timestamp for staleness checking and the
// validated, deduplicated starter candidates.
//
// @joestump 12/22/2026 - Added for issue #260 session starters caching.

nonisolated enum CustomizationStarterContext: Equatable, Hashable, Sendable, Codable {
    case model
    case agent(id: String)

    var key: String {
        switch self {
        case .model:
            return "model"
        case .agent(let id):
            return "agent:\(id)"
        }
    }

    init(key: String) {
        if key.hasPrefix("agent:") {
            let id = String(key.dropFirst("agent:".count))
            self = .agent(id: id)
        } else {
            self = .model
        }
    }
}

nonisolated struct CustomizationStarterPoolRecord: Codable, Equatable, Sendable {
    // MARK: - Properties

    static let fileName = "CustomizationStarterPools.json"

    let contextKey: String
    let generatedAt: Date
    let starters: [CustomizationStarter]

    var context: CustomizationStarterContext {
        CustomizationStarterContext(key: contextKey)
    }

    // MARK: - Init

    init(
        contextKey: String,
        generatedAt: Date,
        starters: [CustomizationStarter]
    ) {
        self.contextKey = contextKey
        self.generatedAt = generatedAt
        self.starters = starters
    }

    init(
        context: CustomizationStarterContext,
        generatedAt: Date,
        starters: [CustomizationStarter]
    ) {
        self.contextKey = context.key
        self.generatedAt = generatedAt
        self.starters = starters
    }
}
