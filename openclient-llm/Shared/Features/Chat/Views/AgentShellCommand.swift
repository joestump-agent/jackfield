//
//  AgentShellCommand.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The command a call to a shell tool ran, read from the call's arguments, so the activity feed
/// can show the command and its output instead of the raw JSON. Everything here is the agent's
/// or the tool's text: it is only shown, after the display rules escape it.
nonisolated struct AgentShellCommand: Equatable, Sendable {
    // MARK: - Properties

    /// Tool names that run a shell command, compared lowercased after any `server__`, `namespace.`,
    /// or `path/` prefix, so `Bash`, `mcp__tools__shell`, and `functions.exec_command` all match.
    static let toolNames: Set<String> = [
        "bash", "bash_tool", "execute_bash", "run_bash", "run_bash_command",
        "sh", "zsh", "powershell", "shell", "shell_tool", "shell_command", "shell_exec", "local_shell",
        "run_shell", "run_shell_command", "execute_shell_command",
        "exec_command", "execute_command", "run_command",
        "terminal", "terminal_command", "run_terminal_cmd", "run_terminal_command", "run_in_terminal"
    ]

    private static let commandKeys = ["command", "cmd", "script", "command_line", "commandLine"]
    private static let descriptionKeys = ["description", "explanation"]
    private static let shellNames: Set<String> = ["bash", "sh", "zsh", "dash", "fish", "ksh"]
    private static let shellScriptFlags: Set<String> = ["-c", "-lc", "-ic", "-lic", "-ilc"]
    private static let outputKeys: Set<String> = ["result", "output", "stdout", "content", "text"]
    private static let titleLength = 160

    /// The command line exactly as the agent sent it.
    let command: String
    /// What the agent said the command does, when it said.
    let description: String?
    /// The arguments other than the command and its description, as pretty-printed JSON with
    /// sorted keys, or `nil` when there are none.
    let otherArguments: String?

    // MARK: - Init

    /// Reads a shell call, or returns `nil` when the tool is not a shell tool or its arguments
    /// carry no command.
    init?(toolName: String, arguments: String) {
        guard Self.isShellTool(toolName),
              let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let commandKey = Self.commandKeys.first(where: { object[$0] != nil }),
              let command = Self.commandLine(from: object[commandKey]) else {
            return nil
        }
        self.command = command
        let descriptionKey = Self.descriptionKeys.first { key in
            (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
        description = descriptionKey.flatMap { object[$0] as? String }
        var remaining = object
        remaining[commandKey] = nil
        if let descriptionKey { remaining[descriptionKey] = nil }
        otherArguments = Self.prettyPrinted(remaining)
    }

    // MARK: - Display

    /// The collapsed row's title: the description, or else `$` and the command's first line.
    /// Control and bidirectional characters are removed and whitespace collapsed.
    var title: String {
        if let description {
            return MCPDisplayText.sanitize(description, fallback: "$", maximumLength: Self.titleLength)
        }
        let firstLine = command
            .split(whereSeparator: \.isNewline)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map(String.init) ?? command
        let line = MCPDisplayText.sanitize(firstLine, fallback: "", maximumLength: Self.titleLength)
        return "$ \(line)"
    }

    /// Whether `title` shows the command, which reads best in a monospaced font.
    var titleIsCommand: Bool {
        description == nil
    }

    // MARK: - Output

    /// The text a shell call printed. A result that wraps its text in JSON, such as
    /// `{"result": "..."}`, `{"stdout": "...", "stderr": "..."}`, or an MCP `content` list of text
    /// items, is unwrapped; any other result is kept whole. Terminal escape sequences are removed.
    static func output(fromResult result: String) -> String {
        guard let data = result.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let text = outputText(from: object, depth: 0) else {
            return removingTerminalEscapes(result)
        }
        return removingTerminalEscapes(text)
    }

    /// `text` without ANSI escape sequences: CSI sequences such as colors and cursor moves, OSC
    /// sequences such as window titles and links, and any other two-character escape.
    static func removingTerminalEscapes(_ text: String) -> String {
        guard text.unicodeScalars.contains("\u{1B}") else { return text }
        var result = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            guard scalar == "\u{1B}" else {
                result.append(scalar)
                continue
            }
            switch scalars.next() {
            case "["?:
                // Parameters and intermediates up to a final byte in @...~.
                while let next = scalars.next(), !(0x40...0x7E).contains(next.value) {}
            case "]"?:
                // Up to BEL or the string terminator ESC \.
                while let next = scalars.next(), next != "\u{07}" {
                    if next == "\u{1B}" {
                        _ = scalars.next()
                        break
                    }
                }
            default:
                break
            }
        }
        return String(result)
    }

    // MARK: - Private

    private static func isShellTool(_ name: String) -> Bool {
        var base = Substring(name.lowercased())
        if let range = base.range(of: "__", options: .backwards) {
            base = base[range.upperBound...]
        }
        if let index = base.lastIndex(where: { $0 == "." || $0 == "/" }) {
            base = base[base.index(after: index)...]
        }
        return toolNames.contains(base.replacingOccurrences(of: "-", with: "_"))
    }

    /// A command given as a string, or as an argument vector such as `["bash", "-lc", "ls"]`,
    /// which shows the script it runs or else its words joined with shell quoting.
    private static func commandLine(from value: Any?) -> String? {
        if let string = value as? String {
            return string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : string
        }
        guard let words = value as? [String], !words.isEmpty else { return nil }
        if words.count == 3,
           let shell = words.first?.split(separator: "/").last.map(String.init),
           shellNames.contains(shell),
           shellScriptFlags.contains(words[1]) {
            return words[2]
        }
        return words.map(quoted).joined(separator: " ")
    }

    private static func quoted(_ word: String) -> String {
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:,+@%"))
        let needsQuotes = word.isEmpty || word.unicodeScalars.contains { !plain.contains($0) }
        guard needsQuotes else { return word }
        return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    private static func prettyPrinted(_ object: [String: Any]) -> String? {
        guard !object.isEmpty,
              let data = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func outputText(from object: Any, depth: Int) -> String? {
        if let text = object as? String { return text }
        guard depth < 4, let dictionary = object as? [String: Any] else { return nil }
        let streams = ["stdout", "stderr"].compactMap { dictionary[$0] as? String }
        if !streams.isEmpty {
            return streams.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        if let items = dictionary["content"] as? [[String: Any]] {
            let texts = items.compactMap { $0["text"] as? String }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")
        }
        guard dictionary.count == 1, let entry = dictionary.first, outputKeys.contains(entry.key) else {
            return nil
        }
        return outputText(from: entry.value, depth: depth + 1)
    }
}
