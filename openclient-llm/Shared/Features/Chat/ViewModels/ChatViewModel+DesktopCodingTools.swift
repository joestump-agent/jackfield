//
//  ChatViewModel+DesktopCodingTools.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension ChatViewModel {
    /// Adds the coding tools, which exist only on supported builds and only once the user has
    /// chosen a coding folder.
    func appendDesktopCodingTools(
        to tools: inout [any ChatToolProtocol], isSupported: Bool = DesktopCodingTools.isSupported
    ) {
        guard isSupported, let workspace = makeDesktopCodingWorkspace() else { return }
        registerCodingTools(into: &tools, workspace: workspace)
    }

    /// Each coding tool registers itself here, in the order the model should discover them.
    func registerCodingTools(into tools: inout [any ChatToolProtocol], workspace: DesktopWorkspace) {
        tools.append(BashTool(workspace: workspace))
        tools.append(ReadFileTool(workspace: workspace))
        tools.append(WriteFileTool(workspace: workspace))
        tools.append(EditFileTool(workspace: workspace))
    }

    func makeDesktopCodingWorkspace() -> DesktopWorkspace? {
        DesktopWorkspace.fromSavedPath(settingsManager.getDesktopCodingWorkspacePath())
    }
}
