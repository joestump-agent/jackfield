//
//  DesktopWorkspace+Instructions.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The project instructions of an attached folder: its `AGENTS.md`, or its `CLAUDE.md` when it has no
/// `AGENTS.md`. The file is resolved through the workspace, so a link cannot pull in a file from
/// outside the folder.
nonisolated struct DesktopWorkspaceInstructions: Sendable, Equatable {
    /// The files that hold project instructions, in order of preference.
    static let fileNames = ["AGENTS.md", "CLAUDE.md"]
    /// Longest text sent to the model, in characters; the model reads the rest with `read`.
    static let maxCharacters = 32_768
    /// Bytes read at most: four per character, UTF-8's widest code point.
    private static let maxBytes = maxCharacters * 4
    /// A larger file is not read at all.
    private static let maxFileSize = 1_048_576

    enum Content: Sendable, Equatable {
        /// The folder has no instructions file, or only empty ones.
        case absent
        /// There is one, but not as a readable text file: a folder, a link out of the folder, binary
        /// content, or a file over the size limit.
        case unreadable
        case text(String, truncated: Bool)
    }

    let workspacePath: String
    /// The file `content` describes.
    var fileName = fileNames[0]
    let content: Content

    var text: String? {
        if case .text(let text, _) = content { text } else { nil }
    }

    static func load(
        from workspace: DesktopWorkspace, fileManager: FileManager = .default
    ) -> DesktopWorkspaceInstructions {
        for fileName in fileNames {
            let content = content(of: fileName, in: workspace, fileManager: fileManager)
            guard content == .absent else {
                return DesktopWorkspaceInstructions(
                    workspacePath: workspace.root.path, fileName: fileName, content: content
                )
            }
        }
        return DesktopWorkspaceInstructions(workspacePath: workspace.root.path, content: .absent)
    }

    static func truncationNote(for fileName: String) -> String {
        "[... \(fileName) is longer than \(maxCharacters) characters and was cut here. "
            + "Use the read tool on \(fileName) to see the rest.]"
    }

    /// The text a file's bytes hold, or why none is used. A cut byte sequence ends on a character
    /// boundary, and a long file ends with a note telling the model it was cut.
    static func text(from data: Data, fileName: String) -> Content {
        var bytes = Array(data.prefix(maxBytes))
        guard !bytes.contains(0) else { return .unreadable }
        let wasCut = data.count > maxBytes
        // A continuation byte right after the cut means the cut split a code point; back up to its lead.
        if wasCut, data[data.startIndex + maxBytes] & 0xC0 == 0x80 {
            while let last = bytes.last, last & 0xC0 == 0x80 { bytes.removeLast() }
            if let last = bytes.last, last >= 0xC0 { bytes.removeLast() }
        }
        guard let text = String(data: Data(bytes), encoding: .utf8) else { return .unreadable }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .absent }
        guard wasCut || text.count > maxCharacters else { return .text(text, truncated: false) }
        return .text(String(text.prefix(maxCharacters)) + "\n\n" + truncationNote(for: fileName), truncated: true)
    }

    private static func content(
        of fileName: String, in workspace: DesktopWorkspace, fileManager: FileManager
    ) -> Content {
        guard let url = try? workspace.resolve(fileName) else { return .unreadable }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .absent }
        guard !isDirectory.boolValue,
              let size = (try? fileManager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
              size.uint64Value <= maxFileSize,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return .unreadable }
        return text(from: data, fileName: fileName)
    }
}
