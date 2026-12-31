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
    /// attached a folder to this chat.
    func appendDesktopCodingTools(
        to tools: inout [any ChatToolProtocol],
        loadedState: LoadedState? = nil,
        isSupported: Bool = DesktopCodingTools.isSupported
    ) {
        guard isSupported, let workspace = makeDesktopCodingWorkspace(for: loadedState) else { return }
        registerCodingTools(into: &tools, workspace: workspace)
    }

    /// Each coding tool registers itself here, in the order the model should discover them.
    func registerCodingTools(into tools: inout [any ChatToolProtocol], workspace: DesktopWorkspace) {
        tools.append(BashTool(workspace: workspace))
        tools.append(ReadFileTool(workspace: workspace))
        tools.append(WriteFileTool(workspace: workspace))
        tools.append(EditFileTool(workspace: workspace))
        tools.append(ListDirectoryTool(workspace: workspace))
        tools.append(GlobTool(workspace: workspace))
        tools.append(GrepTool(workspace: workspace))
    }

    /// The folder attached to this chat, while it still exists. A folder moved or deleted since it
    /// was attached leaves the tools unadvertised instead of failing on every call.
    func makeDesktopCodingWorkspace(for loadedState: LoadedState? = nil) -> DesktopWorkspace? {
        resolvedLoadedState(loadedState)?.attachedWorkspace
    }

    /// Attaches, replaces or removes the chat's coding folder. Only a chat without messages takes
    /// a change: later turns and the transcript depend on the folder the chat started with.
    func attachWorkspace(_ url: URL?) {
        guard case .loaded(var loadedState) = state, loadedState.canChangeAttachedWorkspace else { return }
        setAttachedWorkspacePath(url?.path, in: &loadedState)
        state = .loaded(loadedState)
        persistAttachedWorkspaceBinding(for: loadedState)
    }

    /// Restores the folder a saved chat attached on this Mac, with its project instructions. A
    /// Private Chat stored nothing, so it opens with no folder.
    func restoreAttachedWorkspace(in loadedState: inout LoadedState) {
        setAttachedWorkspacePath(
            isPrivateChat ? nil : workspaceStore.workspacePath(for: loadedState.chatID), in: &loadedState
        )
    }

    /// The attached-folder context sent with the system prompt: the folder path, so the model knows
    /// where it works without asking, its environment, and its project instructions.
    func workspaceContextPrompt(for loadedState: LoadedState) -> String {
        ChatRequestPreparation.workspaceContextPrompt(
            loadedState.workspaceInstructions,
            environment: loadedState.workspaceEnvironment,
            advertisesCodingTools: advertisesDesktopCodingTools(for: loadedState)
        )
    }

    /// Reads the environment again as a turn starts, because the last turn may have switched branches
    /// or changed files. Nothing runs unless the turn advertises the coding tools.
    func refreshWorkspaceEnvironment(
        chatID: UUID,
        isSupported: Bool = DesktopCodingTools.isSupported,
        reader: DesktopGitStateReader = DesktopGitStateReader()
    ) async {
        guard case .loaded(let loadedState) = state, loadedState.chatID == chatID,
              advertisesDesktopCodingTools(for: loadedState, isSupported: isSupported),
              let root = loadedState.attachedWorkspace?.root else { return }
        let git = await reader.read(in: root)
        guard !Task.isCancelled, case .loaded(var current) = state, current.chatID == chatID,
              current.attachedWorkspace?.root == root else { return }
        let environment = DesktopWorkspaceEnvironment.current(workingDirectory: root.path, git: git)
        guard current.workspaceEnvironment != environment else { return }
        current.workspaceEnvironment = environment
        refreshContextUsage(in: &current)
        state = .loaded(current)
    }

    /// Whether a coding tool is advertised to this chat's model right now: the build offers them, the
    /// model can call tools, the folder exists, and at least one coding tool is turned on.
    func advertisesDesktopCodingTools(
        for loadedState: LoadedState, isSupported: Bool = DesktopCodingTools.isSupported
    ) -> Bool {
        isSupported
            && loadedState.selectedModel?.capabilities.contains(.functionCalling) == true
            && BuiltInTool.allCases.contains { $0.isDesktopCodingTool && settingsManager.getIsBuiltInToolEnabled($0) }
            && makeDesktopCodingWorkspace(for: loadedState) != nil
    }

    func setAttachedWorkspacePath(_ path: String?, in loadedState: inout LoadedState) {
        loadedState.attachedWorkspacePath = path
        let workspace = loadedState.attachedWorkspace
        loadedState.workspaceInstructions = workspace.map { DesktopWorkspaceInstructions.load(from: $0) }
        loadedState.workspaceEnvironment = workspace.map { .current(workingDirectory: $0.root.path) }
        refreshContextUsage(in: &loadedState)
    }

    /// Keeps this Mac's record of the chat's folder in step with the chat: a saved chat remembers
    /// the folder, and a Private Chat leaves no trace of it.
    func persistAttachedWorkspaceBinding(for loadedState: LoadedState) {
        workspaceStore.setWorkspacePath(
            isPrivateChat ? nil : loadedState.attachedWorkspacePath, for: loadedState.chatID
        )
    }
}
