//
//  BuiltInTool+DesktopCoding.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated enum DesktopCodingTools {
    /// Tool names shared with common coding harnesses so models find them without new guidance.
    static let names: Set<String> = ["bash", "read", "write", "edit", "ls", "glob", "grep"]

    /// Coding tools need to start processes and reach files outside the app container, which the App
    /// Sandbox forbids. Only the direct-download Mac build runs without it.
    static let isSupported: Bool = {
        #if os(macOS) && MACOS_DMG
        true
        #else
        false
        #endif
    }()

    /// Largest text a coding tool returns to the model; the agent loop bounds it further to the input budget.
    static let resultCharacterLimit = 20_000
}

extension BuiltInTool {
    /// Whether the tool acts on the user's coding folder. These tools are advertised only on supported
    /// builds and only after the user attaches that folder to the chat.
    var isDesktopCodingTool: Bool {
        DesktopCodingTools.names.contains(rawValue)
    }

    /// Whether the current build can offer this tool at all.
    var isSupported: Bool {
        isSupported(codingToolsSupported: DesktopCodingTools.isSupported)
    }

    /// Whether the tool can be offered on a build where the coding tools are, or are not, available.
    func isSupported(codingToolsSupported: Bool) -> Bool {
        !isDesktopCodingTool || codingToolsSupported
    }

    static var supportedCases: [BuiltInTool] {
        supportedCases(codingToolsSupported: DesktopCodingTools.isSupported)
    }

    static func supportedCases(codingToolsSupported: Bool) -> [BuiltInTool] {
        allCases.filter { $0.isSupported(codingToolsSupported: codingToolsSupported) }
    }
}
