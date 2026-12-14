//
//  AgentToolCallState.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct AgentToolCallState: Equatable, Identifiable {
    // MARK: - Properties

    enum Outcome: Equatable {
        case running
        case completed
        case failed
        case denied
        case skipped
    }

    let id: String
    let name: String
    let displayName: String
    /// Raw argument JSON exactly as the model sent it.
    let arguments: String
    /// The bounded result stored in the transcript, or `nil` while the call is running.
    let result: String?

    var outcome: Outcome {
        Self.outcome(forResult: result)
    }

    /// Pretty-printed, sorted argument JSON for display.
    var formattedArguments: String {
        guard let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let formatted = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ),
              let text = String(data: formatted, encoding: .utf8) else {
            return MCPDisplayText.escapedForCodeDisplay(arguments)
        }
        return MCPDisplayText.escapedForCodeDisplay(text)
    }

    /// The result with any untrusted-tool envelope removed and control characters escaped.
    var displayResult: String? {
        guard let result else { return nil }
        return MCPDisplayText.escapedForCodeDisplay(Self.unwrappedResult(result))
    }

    /// The model-supplied tool name with control characters escaped.
    var displayToolName: String { MCPDisplayText.escapedForCodeDisplay(name) }

    /// The model-supplied call ID with control characters escaped.
    var displayToolCallId: String { MCPDisplayText.escapedForCodeDisplay(id) }

    var symbolName: String {
        switch name {
        case "web_search":
            "globe"
        case BuiltInTool.currentDatetime.rawValue:
            "clock"
        case BuiltInTool.location.rawValue:
            "mappin.and.ellipse"
        case BuiltInTool.saveMemory.rawValue, BuiltInTool.deleteMemory.rawValue:
            "brain"
        case BuiltInTool.analyzeImages.rawValue, BuiltInTool.listImageAttachments.rawValue,
             BuiltInTool.generateImage.rawValue, BuiltInTool.editImage.rawValue:
            "photo"
        case MCPToolSearchTool.name:
            "magnifyingglass"
        default:
            "hammer"
        }
    }

    // MARK: - Outcome

    /// Tool text is model-facing, so the outcome is inferred from the stable result prefixes.
    static func outcome(forResult result: String?) -> Outcome {
        guard let result else { return .running }
        let text = unwrappedResult(result)
        if text.hasPrefix("Error executing ") { return .failed }
        if ToolRegistry.isDenialResult(text) { return .denied }
        if text.hasPrefix("Tool execution skipped:") { return .skipped }
        return .completed
    }

    /// Untrusted tool results are persisted as a single-key JSON envelope.
    private static func unwrappedResult(_ result: String) -> String {
        guard let data = result.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object.count == 1,
              let text = object["untrustedExternalToolResult"] as? String else {
            return result
        }
        return text
    }
}
