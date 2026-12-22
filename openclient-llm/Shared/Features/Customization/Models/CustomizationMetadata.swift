//
//  CustomizationMetadata.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Customization Metadata Answer
//
// The typed answer a customization metadata run produces: a single-line title, up to three
// tags and at most one existing project. The answer is located tolerantly inside code fences
// and prose, sanitized through CustomizationJSON, and fields that fail the shared length
// rules are rejected rather than accepted.
//
// @joestump 12/22/2026 - Added with the customization model setting and generator.

nonisolated struct CustomizationMetadata: Equatable, Sendable {
    // MARK: - Properties

    /// The single-line title, or nil when the answer's title is missing or oversized.
    let title: String?
    /// Up to three tags, each within the tag character limit.
    let tags: [String]
    /// The name of at most one existing project, or nil when none fits.
    let project: String?

    // MARK: - Parsing

    /// Parses a metadata answer, tolerating code fences and surrounding prose.
    /// Returns nil when the reply holds no decodable JSON object.
    static func parse(from answer: String) -> CustomizationMetadata? {
        guard let data = CustomizationJSON.firstJSONObject(from: answer),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return nil
        }
        return CustomizationMetadata(
            title: sanitizedTitle(payload.title),
            tags: sanitizedTags(payload.tags),
            project: sanitizedProject(payload.project)
        )
    }

    // MARK: - Private

    private struct Payload: Decodable {
        let title: String?
        let tags: [String]?
        let project: String?
    }

    private static func sanitizedTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let title = CustomizationJSON.singleLine(raw)
        guard CustomizationJSON.withinCharacterLimit(title, limit: CustomizationPrompt.titleCharacterLimit) else {
            return nil
        }
        return title
    }

    private static func sanitizedTags(_ raw: [String]?) -> [String] {
        guard let raw else { return [] }
        return raw
            .map { CustomizationJSON.singleLine($0) }
            .filter { CustomizationJSON.withinCharacterLimit($0, limit: CustomizationPrompt.tagCharacterLimit) }
            .prefix(CustomizationPrompt.maximumMetadataTagCount)
            .map { $0 }
    }

    private static func sanitizedProject(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let project = CustomizationJSON.singleLine(raw)
        return project.isEmpty ? nil : project
    }
}
