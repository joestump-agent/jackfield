//
//  CustomizationStarterPool.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization Starter Pool Answer
//
// The typed answer a starter-pool run produces: single-line starter prompts, each carrying an
// icon from the fixed SF Symbol allow-list. Answers are located tolerantly inside code fences
// and prose, sanitized through CustomizationJSON, deduplicated, and anything failing the
// shared length rules is dropped.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

nonisolated struct CustomizationStarter: Codable, Equatable, Sendable {
    // MARK: - Properties

    /// An SF Symbol name from the customization icon allow-list.
    let icon: String
    /// The single-line starter prompt the user can tap to begin a conversation.
    let text: String
}

nonisolated struct CustomizationStarterPool: Codable, Equatable, Sendable {
    // MARK: - Properties

    /// The distinct, validated starter candidates.
    let starters: [CustomizationStarter]

    // MARK: - Parsing

    /// Parses a starter-pool answer, tolerating code fences and surrounding prose.
    /// Returns nil when the reply holds no decodable JSON object or no usable starters.
    static func parse(from answer: String) -> CustomizationStarterPool? {
        CustomizationJSON.firstAnswer(in: answer) { data in
            guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
            var seenTexts = Set<String>()
            let starters = (payload.starters ?? []).compactMap { entry -> CustomizationStarter? in
                let text = CustomizationJSON.singleLine(entry.text ?? "")
                guard CustomizationJSON.withinCharacterLimit(text, limit: CustomizationPrompt.starterCharacterLimit)
                else { return nil }
                guard seenTexts.insert(text.lowercased()).inserted else { return nil }
                return CustomizationStarter(icon: resolvedIcon(entry.icon), text: text)
            }
            guard !starters.isEmpty else { return nil }
            return CustomizationStarterPool(starters: starters)
        }
    }

    // MARK: - Private

    private struct Payload: Decodable {
        let starters: [Starter]?
    }

    private struct Starter: Decodable {
        let icon: String?
        let text: String?
    }

    private static func resolvedIcon(_ raw: String?) -> String {
        guard let raw else { return CustomizationPrompt.defaultStarterIcon }
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return CustomizationPrompt.starterIconAllowlist.first { $0.lowercased() == candidate }
            ?? CustomizationPrompt.defaultStarterIcon
    }
}
