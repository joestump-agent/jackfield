//
//  KagentTurnEventMapper+Metadata.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import SwiftProtobuf

/// What kagent says about a task, a message, or an artifact in its A2A metadata. Every value is
/// read as data and bounded: a missing or malformed one is absent, never a failure.
nonisolated extension KagentTurnEventMapper {
    /// Where a message or an artifact sits on the session's timeline, as an RFC 3339 time.
    nonisolated static let timelinePositionKey = "kagent.dev/a2a/timeline-position"

    /// When the task was created, as an RFC 3339 time.
    nonisolated static let taskCreatedAtKey = "kagent.dev/a2a/task-created-at"

    /// The tokens of a whole task, on the task.
    nonisolated static let taskUsageKey = "https://kagent.dev/extensions/usage/v1"

    /// The tokens of one model call, on the artifact the call produced.
    nonisolated static let artifactUsageKey = "kagent.dev/a2a/usage"

    /// kagent's human-in-the-loop extension: the URI a client activates, and the metadata key
    /// a pause's request and its answer are carried under.
    nonisolated static let humanInputExtensionURI = "https://kagent.dev/extensions/hitl/v1"

    /// The metadata key of a text part that is the model's reasoning rather than its answer.
    nonisolated static let thoughtKey = "kagent.dev/a2a/thought"

    /// The most tokens one count is believed to hold. A larger number is not a count.
    private nonisolated static let maximumTokenCount = 1_000_000_000_000.0

    // MARK: - Times

    /// The time kagent placed a message or an artifact at.
    static func timelinePosition(in metadata: Google_Protobuf_Struct) -> Date? {
        date(metadata.fields[timelinePositionKey])
    }

    /// An RFC 3339 time with up to nanoseconds, which is how protobuf writes a timestamp as JSON.
    static func date(_ value: Google_Protobuf_Value?) -> Date? {
        guard let value, case .stringValue(let text) = value.kind, !text.isEmpty, text.utf8.count <= 64,
              let json = try? value.jsonString(),
              let timestamp = try? Google_Protobuf_Timestamp(jsonString: json) else {
            return nil
        }
        return date(timestamp)
    }

    /// A timestamp's date, unless it is the unset one.
    static func date(_ timestamp: Google_Protobuf_Timestamp) -> Date? {
        timestamp.seconds > 0 ? timestamp.date : nil
    }

    /// How long a turn took: from when kagent created its task to the time of the status that
    /// reports what the turn used. kagent states no generation time, so this stands in for one. It
    /// also holds the time the turn waited and ran its tools, which makes the rate an understatement.
    static func turnSeconds(from createdAt: Date?, to reportedAt: Date?) -> Double? {
        guard let createdAt, let reportedAt else { return nil }
        let seconds = reportedAt.timeIntervalSince(createdAt)
        return seconds > 0 ? seconds : nil
    }

    /// A turn's usage with the time it took, when kagent said when the turn began and was reported.
    static func timed(_ usage: TokenUsage?, by seconds: Double?) -> TokenUsage? {
        guard let usage, let seconds else { return usage }
        return TokenUsage(
            promptTokens: usage.promptTokens,
            completionTokens: usage.completionTokens,
            totalTokens: usage.totalTokens,
            generationSeconds: seconds
        )
    }

    // MARK: - Thinking

    static func isThought(_ part: Lf_A2a_V1_Part) -> Bool {
        if case .boolValue(true)? = part.metadata.fields[thoughtKey]?.kind { return true }
        return false
    }

    /// What the agent thought in a message or an artifact: its thought parts joined.
    static func thoughtText(of parts: [Lf_A2a_V1_Part]) -> String {
        parts.reduce(into: "") { text, part in
            if case .text(let value)? = part.content, isThought(part) { text += value }
        }
    }

    /// The id an artifact's thinking is shown under, beside the artifact's own text and tools.
    static func thoughtID(forArtifact artifactID: String) -> String {
        "\(artifactID)/thought"
    }

    // MARK: - Token usage

    /// The tokens a whole task used.
    static func taskUsage(in metadata: Google_Protobuf_Struct) -> TokenUsage? {
        usage(metadata.fields[taskUsageKey], input: "inputTokens", output: "outputTokens", total: "totalTokens")
    }

    /// The tokens of the model call that produced an artifact.
    static func artifactUsage(in metadata: Google_Protobuf_Struct) -> TokenUsage? {
        usage(
            metadata.fields[artifactUsageKey],
            input: "promptTokenCount", output: "candidatesTokenCount", total: "totalTokenCount"
        )
    }

    /// The usage of the last artifact that carries one.
    static func latestArtifactUsage(in artifacts: [Lf_A2a_V1_Artifact]) -> TokenUsage? {
        artifacts.reversed().lazy.compactMap { artifactUsage(in: $0.metadata) }.first
    }

    private static func usage(
        _ value: Google_Protobuf_Value?, input: String, output: String, total: String
    ) -> TokenUsage? {
        guard case .structValue(let object)? = value?.kind else { return nil }
        let promptTokens = count(object.fields[input]) ?? 0
        let completionTokens = count(object.fields[output]) ?? 0
        let totalTokens = count(object.fields[total]) ?? promptTokens + completionTokens
        // A count of nothing is a turn that has not run yet, not a usage to show.
        guard totalTokens > 0 else { return nil }
        return TokenUsage(promptTokens: promptTokens, completionTokens: completionTokens, totalTokens: totalTokens)
    }

    /// A struct holds every number as a double.
    private static func count(_ value: Google_Protobuf_Value?) -> Int? {
        guard case .numberValue(let number)? = value?.kind, number >= 0, number <= maximumTokenCount else {
            return nil
        }
        return Int(number)
    }
}
