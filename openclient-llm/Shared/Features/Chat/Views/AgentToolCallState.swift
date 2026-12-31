//
//  AgentToolCallState.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

enum AgentFileOperationKind: Equatable {
    case read, write, edit, delete, list, search
}

/// A tool call as its rows show it. What a row draws on every pass is worked out when the state is made, because a chat
/// draws its rows again whenever the transcript changes; `AgentToolCallStateCache` keeps the states between passes.
struct AgentToolCallState: Equatable, Identifiable {
    // MARK: - Properties

    /// Everything a state is made from: two calls with equal sources have equal states.
    struct Source: Equatable {
        let id: String
        let name: String
        let displayName: String
        let arguments: String
        let result: String?
        var showsMonospacedName = false
        var displayDescription: String?
        var serverIconReference: MCPServerIconReference?
    }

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
    /// The recognized file operation and its target path, or `nil` for any other call.
    let fileOperation: FileOperation?
    /// The brand icon of the MCP server the tool belongs to, or `nil` for built-ins and unknown tools.
    let serverIconReference: MCPServerIconReference?
    let outcome: Outcome
    /// The checklist a `todos` call carries, or `nil` for any other call, an empty list, or
    /// arguments the tool refuses. A refused call shows its arguments and error result like any
    /// other failed call, so the row never shows a checklist the tool did not accept.
    let todosChecklist: [TodoChecklistItem]?
    /// The collapsed row's title: a shell command, file path, todos progress, or the tool's display name.
    let title: String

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
        self.init(Source(
            id: id,
            name: name,
            displayName: displayName,
            arguments: arguments,
            result: result,
            showsMonospacedName: showsMonospacedName,
            displayDescription: displayDescription,
            serverIconReference: serverIconReference
        ))
    }

    init(_ source: Source) {
        id = source.id
        name = source.name
        displayName = source.displayName
        showsMonospacedName = source.showsMonospacedName
        displayDescription = source.displayDescription
        serverIconReference = source.serverIconReference
        arguments = source.arguments
        result = source.result
        outcome = Self.outcome(forResult: source.result)
        let shellCommand = AgentShellCommand(toolName: source.name, arguments: source.arguments)
        let fileOperation = FileOperation(toolName: source.name, arguments: source.arguments)
        let todosChecklist = Self.todosChecklist(toolName: source.name, arguments: source.arguments)
        self.shellCommand = shellCommand
        self.fileOperation = fileOperation
        self.todosChecklist = todosChecklist
        if let shellCommand {
            title = shellCommand.title
        } else if let fileOperation {
            title = fileOperation.path
        } else if let todosChecklist {
            let completed = todosChecklist.filter { $0.status == .completed }.count
            title = String(localized: "\(source.displayName) · \(completed)/\(todosChecklist.count)")
        } else {
            title = source.displayName
        }
    }

    private static func todosChecklist(toolName: String, arguments: String) -> [TodoChecklistItem]? {
        guard BuiltInTool(rawValue: toolName) == .todos,
              let todos = try? TodosTool.items(from: arguments), !todos.isEmpty else {
            return nil
        }
        return todos
    }

    /// Whether `title` is a raw identifier, command line, or file path, shown in a monospaced font.
    var showsMonospacedTitle: Bool {
        if fileOperation != nil { return true }
        return shellCommand.map(\.titleIsCommand) ?? showsMonospacedName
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
        if let fileOperation {
            return fileOperation.symbolName
        }
        if let builtIn = BuiltInTool(rawValue: name) {
            return builtIn.symbolName
        }
        if name == MCPToolSearchTool.name {
            return "magnifyingglass"
        }
        return "hammer"
    }

    // MARK: - File Operation

    /// A common file tool's operation and sanitized target path. Calls without a path stay generic.
    struct FileOperation: Equatable {
        private static let kinds: [String: AgentFileOperationKind] = [
            "read": .read, "readfile": .read, "fileread": .read,
            "getfile": .read, "getfilecontents": .read,
            "write": .write, "writefile": .write, "filewrite": .write, "createfile": .write,
            "edit": .edit, "editfile": .edit, "strreplaceeditor": .edit,
            "strreplace": .edit, "replaceinfile": .edit, "applypatch": .edit,
            "delete": .delete, "deletefile": .delete, "removefile": .delete,
            "list": .list, "listfiles": .list, "listdirectory": .list, "ls": .list,
            "search": .search, "searchfiles": .search, "grep": .search, "glob": .search
        ]
        private static let pathKeys = [
            "path", "file_path", "filePath", "filename", "file_name", "directory", "dir"
        ]
        private static let titleLength = 160

        let kind: AgentFileOperationKind
        let path: String

        init?(toolName: String, arguments: String) {
            guard let kind = Self.kinds[Self.normalizedToolName(toolName)],
                  let data = arguments.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let path = Self.path(from: object) else {
                return nil
            }
            self.kind = kind
            self.path = path
        }

        var symbolName: String {
            switch kind {
            case .read: "doc.text"
            case .write: "square.and.pencil"
            case .edit: "pencil"
            case .delete: "trash"
            case .list: "folder"
            case .search: "magnifyingglass"
            }
        }

        var accessibilityName: String {
            switch kind {
            case .read: String(localized: "Read File")
            case .write: String(localized: "Write File")
            case .edit: String(localized: "Edit File")
            case .delete: String(localized: "Delete File")
            case .list: String(localized: "List Directory")
            case .search: String(localized: "Search Files")
            }
        }

        private static func normalizedToolName(_ name: String) -> String {
            var base = Substring(name.lowercased())
            if let range = base.range(of: "__", options: .backwards) {
                base = base[range.upperBound...]
            }
            if let index = base.lastIndex(where: { $0 == "." || $0 == "/" }) {
                base = base[base.index(after: index)...]
            }
            return String(base.filter { $0.isLetter || $0.isNumber })
        }

        private static func path(from object: [String: Any]) -> String? {
            for key in pathKeys {
                guard let value = object[key] as? String else { continue }
                let path = MCPDisplayText.sanitize(value, fallback: "", maximumLength: titleLength)
                if !path.isEmpty { return path }
            }
            return nil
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
