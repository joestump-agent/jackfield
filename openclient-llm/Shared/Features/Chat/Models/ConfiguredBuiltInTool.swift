//
//  ConfiguredBuiltInTool.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 11/09/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

struct ConfiguredBuiltInTool: AuthorizableToolProtocol {
    let tool: any ChatToolProtocol
    let settingsManager: SettingsManagerProtocol

    var definition: ToolDefinition { tool.definition }

    var isAvailableForAdvertisement: Bool {
        isEnabled && permission != .deny && tool.isAvailableForAdvertisement
    }

    var authorizationMetadata: MCPToolAuthorizationMetadata {
        MCPToolAuthorizationMetadata(
            toolId: identifier?.rawValue ?? definition.function.name,
            displayName: identifier?.displayName ?? definition.function.name,
            serverName: String(localized: "This Device"),
            toolDescription: definition.function.description,
            permissionKey: identifier?.permissionStorageKey ?? definition.function.name,
            permission: permission,
            source: .builtIn
        )
    }

    private var identifier: BuiltInTool? {
        BuiltInTool(rawValue: definition.function.name)
    }

    private var isEnabled: Bool {
        guard let identifier else { return false }
        return settingsManager.getIsBuiltInToolEnabled(identifier)
    }

    private var permission: MCPToolPermission {
        guard let identifier else { return .alwaysAllow }
        return settingsManager.getBuiltInToolPermission(for: identifier)
    }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try await executeAuthorized(arguments: arguments, approvedByUser: false)
    }

    func executeAuthorized(arguments: String, approvedByUser: Bool) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        guard isEnabled else { return disabledResult }
        try validatePermission(approvedByUser: approvedByUser)
        return try await tool.execute(arguments: arguments)
    }

    func validateForAuthorization(arguments: String) throws {
        guard isEnabled else { throw ConfiguredBuiltInToolError.disabled }
    }

    func validateBeforeExecution(arguments: String, approvedByUser: Bool) throws {
        try validateForAuthorization(arguments: arguments)
        try validatePermission(approvedByUser: approvedByUser)
    }

    private func validatePermission(approvedByUser: Bool) throws {
        let current = permission
        if approvedByUser {
            guard current != .deny else { throw ConfiguredBuiltInToolError.permissionChanged }
        } else {
            guard current == .alwaysAllow else { throw ConfiguredBuiltInToolError.permissionChanged }
        }
    }

    private var disabledResult: ToolExecutionResult {
        ToolExecutionResult(text: ConfiguredBuiltInToolError.disabled.errorDescription ?? "")
    }
}

nonisolated enum ConfiguredBuiltInToolError: LocalizedError {
    case disabled
    case permissionChanged

    var errorDescription: String? {
        switch self {
        case .disabled:
            String(localized: "This tool is disabled in OpenClient settings. Do not retry it.")
        case .permissionChanged:
            String(localized: "This tool's permission changed in OpenClient settings. Do not retry it.")
        }
    }
}
