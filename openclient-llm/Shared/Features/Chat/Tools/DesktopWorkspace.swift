//
//  DesktopWorkspace.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The folder the user attached to a chat for coding tools. Every file tool resolves its path through
/// `resolve(_:)`, which keeps the result inside the folder.
nonisolated struct DesktopWorkspace: Sendable, Equatable {
    static let maxPathLength = 4_096

    let root: URL

    init(root: URL) {
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
    }

    /// Builds the workspace from an attached folder path. Returns nil when no folder is attached or the
    /// folder no longer exists, so the tools stay unadvertised instead of failing on every call.
    static func fromSavedPath(_ path: String?, fileManager: FileManager = .default) -> DesktopWorkspace? {
        guard let path, !path.isEmpty else { return nil }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return DesktopWorkspace(root: root)
    }

    /// Resolves an absolute or workspace-relative path. An empty path is the workspace root.
    func resolve(_ path: String) throws -> URL {
        guard path.utf8.count <= Self.maxPathLength, !path.contains("\0") else {
            throw DesktopWorkspaceError.invalidPath
        }
        // Whitespace is kept, so a file whose name starts with a space stays addressable.
        let candidate = path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? root
            : path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appending(path: path)
        let resolved = Self.resolvingSymlinksInExistingAncestor(of: candidate).standardizedFileURL
        guard resolved.path == root.path || resolved.path.hasPrefix(root.path == "/" ? "/" : root.path + "/") else {
            throw DesktopWorkspaceError.outsideWorkspace
        }
        return resolved
    }

    /// `resolvingSymlinksInPath` leaves a path alone when its last component does not exist, so a
    /// symlink earlier in the path could slip through. Resolve the nearest ancestor that exists
    /// and append the missing tail again.
    private static func resolvingSymlinksInExistingAncestor(of url: URL) -> URL {
        var ancestor = url
        var tail: [String] = []
        let fileManager = FileManager.default
        while !fileManager.fileExists(atPath: ancestor.path), !ancestor.path.isEmpty, ancestor.path != "/" {
            tail.insert(ancestor.lastPathComponent, at: 0)
            ancestor.deleteLastPathComponent()
        }
        return tail.reduce(ancestor.resolvingSymlinksInPath()) { $0.appending(path: $1) }
    }
}

nonisolated enum DesktopWorkspaceError: LocalizedError {
    case invalidPath
    case outsideWorkspace

    var errorDescription: String? {
        switch self {
        case .invalidPath:
            "The path is not a valid file path."
        case .outsideWorkspace:
            "The path is outside the coding folder. Use a path inside the folder attached to the chat."
        }
    }
}
