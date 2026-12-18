//
//  MCPToolAuthorization.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated enum ToolAuthorizationSource: Equatable, Sendable {
    case mcpServer
    case builtIn
}

protocol AuthorizableToolProtocol: ChatToolProtocol {
    var authorizationMetadata: MCPToolAuthorizationMetadata { get }
    /// The brand icon of the MCP server the tool belongs to, shown when the tool is called.
    var serverIconReference: MCPServerIconReference? { get }
    func validateForAuthorization(arguments: String) throws
    func validateBeforeExecution(arguments: String, approvedByUser: Bool) throws
    func executeAuthorized(arguments: String, approvedByUser: Bool) async throws -> ToolExecutionResult
}

protocol MCPAuthorizableToolProtocol: AuthorizableToolProtocol {
    var isAvailableForAdvertisement: Bool { get }
}

extension AuthorizableToolProtocol {
    var serverIconReference: MCPServerIconReference? { nil }
}

nonisolated struct MCPToolAuthorizationMetadata: Equatable, Sendable {
    let toolId: String
    let displayName: String
    let serverName: String
    let toolDescription: String?
    let permissionKey: String
    let permission: MCPToolPermission
    let source: ToolAuthorizationSource

    init(
        toolId: String,
        displayName: String,
        serverName: String,
        toolDescription: String?,
        permissionKey: String,
        permission: MCPToolPermission,
        source: ToolAuthorizationSource = .mcpServer
    ) {
        self.toolId = toolId
        self.displayName = displayName
        self.serverName = serverName
        self.toolDescription = toolDescription
        self.permissionKey = permissionKey
        self.permission = permission
        self.source = source
    }

    func withPermission(_ permission: MCPToolPermission) -> MCPToolAuthorizationMetadata {
        MCPToolAuthorizationMetadata(
            toolId: toolId,
            displayName: displayName,
            serverName: serverName,
            toolDescription: toolDescription,
            permissionKey: permissionKey,
            permission: permission,
            source: source
        )
    }
}

nonisolated struct MCPToolAuthorizationRequest: Equatable, Identifiable, Sendable {
    let id: UUID
    let toolCallId: String
    let toolName: String
    let arguments: String
    let metadata: MCPToolAuthorizationMetadata
    /// The brand icon of the server a call goes to, or `nil` when the server has none.
    var serverIconReference: MCPServerIconReference? = nil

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

    var displayToolName: String {
        MCPDisplayText.sanitize(
            toolName,
            fallback: String(localized: "External MCP tool"),
            maximumLength: 160
        )
    }
}

nonisolated enum MCPToolAuthorizationDecision: Equatable, Sendable {
    case allowOnce
    case denyOnce
    case alwaysAllow
    case alwaysDeny

    var allowsExecution: Bool {
        switch self {
        case .allowOnce, .alwaysAllow: true
        case .denyOnce, .alwaysDeny: false
        }
    }

    var isPermanent: Bool {
        switch self {
        case .alwaysAllow, .alwaysDeny: true
        case .allowOnce, .denyOnce: false
        }
    }
}

nonisolated struct MCPToolAuthorizationBatch: Equatable, Identifiable, Sendable {
    let id: UUID
    let requests: [MCPToolAuthorizationRequest]
    var decisions: [UUID: MCPToolAuthorizationDecision]

    var isComplete: Bool {
        requests.allSatisfy { decisions[$0.id] != nil }
    }
}

@MainActor
protocol MCPToolAuthorizing: Sendable {
    func authorize(
        _ requests: [MCPToolAuthorizationRequest]
    ) async throws -> [UUID: MCPToolAuthorizationDecision]
}
