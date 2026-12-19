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
    /// The localized built-in name, the title a server publishes for an MCP tool, or the sanitized tool name.
    let displayName: String
    /// Whether `displayName` is a raw tool identifier, which is shown in a monospaced font.
    let showsMonospacedName: Bool
    /// The description a server publishes for the tool, shown as a tooltip.
    let displayDescription: String?
    /// Raw argument JSON exactly as the model sent it.
    let arguments: String
    /// The bounded result stored in the transcript, or `nil` while the call is running.
    let result: String?
    /// The command a call to a shell tool ran, or `nil` for any other call.
    let shellCommand: AgentShellCommand?
    /// The brand icon of the MCP server the tool belongs to, or `nil` for built-ins and unknown tools.
    let serverIconReference: MCPServerIconReference?

    init(
        id: String,
        name: String,
        displayName: String,
        arguments: String,
        result: String?,
        showsMonospacedName: Bool = false,
        displayDescription: String? = nil,
        serverIconReference: MCPServerIconReference? = nil
    ) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.showsMonospacedName = showsMonospacedName
        self.displayDescription = displayDescription
        self.serverIconReference = serverIconReference
        self.arguments = arguments
        self.result = result
        shellCommand = AgentShellCommand(toolName: name, arguments: arguments)
    }

    var outcome: Outcome {
        Self.outcome(forResult: result)
    }

    /// The collapsed row's title: what a shell call ran, the todos progress, otherwise the tool's display name.
    var title: String {
        if let shellCommand { return shellCommand.title }
        if let todos = todosChecklist {
            let completed = todos.filter { $0.status == .completed }.count
            return String(localized: "\(displayName) · \(completed)/\(todos.count)")
        }
        return displayName
    }

    /// The checklist a `todos` call carries, or `nil` for any other call, an empty list, or
    /// arguments the tool refuses. A refused call shows its arguments and error result like any
    /// other failed call, so the row never shows a checklist the tool did not accept.
    var todosChecklist: [TodoChecklistItem]? {
        guard BuiltInTool(rawValue: name) == .todos,
              let todos = try? TodosTool.items(from: arguments), !todos.isEmpty else {
            return nil
        }
        return todos
    }

    /// Whether `title` is a raw identifier or a command line, which is shown in a monospaced font.
    var showsMonospacedTitle: Bool {
        shellCommand.map(\.titleIsCommand) ?? showsMonospacedName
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

    /// The display result pretty-printed when it is a JSON object or array.
    var formattedResult: String? {
        displayResult.map { MCPDisplayText.prettyPrintedJSON($0) ?? $0 }
    }

    /// A shell call's command with control characters escaped.
    var displayCommand: String? {
        shellCommand.map { MCPDisplayText.escapedForCodeDisplay($0.command) }
    }

    /// What a shell call printed, unwrapped from the JSON its result came in, without terminal
    /// escape sequences, pretty-printed when it is a JSON object or array, and with control
    /// characters escaped. `nil` for any other call, or while the call is running.
    var displayOutput: String? {
        guard shellCommand != nil, let result else { return nil }
        let output = AgentShellCommand.output(fromResult: Self.unwrappedResult(result))
        return MCPDisplayText.escapedForCodeDisplay(MCPDisplayText.prettyPrintedJSON(output) ?? output)
    }

    /// The model-supplied tool name with control characters escaped.
    var displayToolName: String { MCPDisplayText.escapedForCodeDisplay(name) }

    /// The model-supplied call ID with control characters escaped.
    var displayToolCallId: String { MCPDisplayText.escapedForCodeDisplay(id) }

    var symbolName: String {
        if shellCommand != nil {
            return "terminal"
        }
        if let builtIn = BuiltInTool(rawValue: name) {
            return builtIn.symbolName
        }
        if name == MCPToolSearchTool.name {
            return "magnifyingglass"
        }
        return "hammer"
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
