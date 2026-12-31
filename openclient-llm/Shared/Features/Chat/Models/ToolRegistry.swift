//
//  ToolRegistry.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 05/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

actor ToolExecutionPermit {
    private var wasConsumed = false

    func consume() -> Bool {
        guard !wasConsumed else { return false }
        wasConsumed = true
        return true
    }
}

enum ToolRegistryError: LocalizedError, Sendable {
    case permitAlreadyUsed

    var errorDescription: String? {
        String(localized: "The tool execution permit was already used.")
    }
}

struct ToolRegistry: Sendable {
    // MARK: - Authorization

    struct AuthorizationPlan: Sendable {
        fileprivate let entries: [PlannedToolCall]

        var requiresUserDecision: Bool {
            entries.contains { entry in
                if case .ask = entry { return true }
                return false
            }
        }

        var requiresUserAnswer: Bool {
            entries.contains { entry in
                switch entry {
                case .automatic(_, let tool, _): tool?.userQuestionTool != nil
                case .ask(_, let tool, _): tool.userQuestionTool != nil
                case .denied: false
                }
            }
        }
    }

    struct AuthorizedInvocation: Sendable {
        let toolCall: ToolCall
        fileprivate let tool: (any ChatToolProtocol)?
        fileprivate let approvedByUser: Bool?
        fileprivate var userQuestionReply: UserQuestionReply?
        fileprivate let permit = ToolExecutionPermit()

        fileprivate func replaying(_ reply: UserQuestionReply) -> Self {
            var copy = self
            copy.userQuestionReply = reply
            return copy
        }

        fileprivate init(
            toolCall: ToolCall,
            tool: (any ChatToolProtocol)?,
            approvedByUser: Bool?
        ) {
            self.toolCall = toolCall
            self.tool = tool
            self.approvedByUser = approvedByUser
        }
    }

    enum AuthorizationOutcome: Sendable {
        case authorized(AuthorizedInvocation)
        case denied(toolCall: ToolCall, reason: String)
    }

    // MARK: - Properties

    private let tools: [String: any ChatToolProtocol]
    private let definitionOrder: [String]
    private let mcpAuthorizer: (any MCPToolAuthorizing)?

    var definitions: [ToolDefinition] {
        definitionOrder.compactMap { name in
            guard let tool = tools[name],
                  !(tool is any MCPAuthorizableToolProtocol), tool.isAvailableForAdvertisement else { return nil }
            return tool.definition
        }
    }

    func definitions(loadingMCP names: [String]) -> [ToolDefinition] {
        var seen = Set<String>()
        return definitions + names.compactMap { name in
            guard seen.insert(name).inserted else { return nil }
            return mcpDefinition(named: name)
        }
    }

    func mcpDefinition(named name: String) -> ToolDefinition? {
        guard let tool = tools[name] as? MCPTool, tool.isAvailableForAdvertisement else { return nil }
        return tool.definition
    }

    // MARK: - Init

    init(
        tools: [any ChatToolProtocol],
        servers: [MCPServerInfo] = [],
        mcpAuthorizer: (any MCPToolAuthorizing)? = nil,
        a2a: A2AToolContext? = nil
    ) {
        var registered: [String: any ChatToolProtocol] = [:]
        var order: [String] = []
        for tool in tools {
            let name = (tool as? MCPTool)?.toolName ?? tool.definition.function.name
            if registered[name] == nil {
                registered[name] = tool
                order.append(name)
            }
        }
        let catalog = order.compactMap { registered[$0] as? MCPTool }
        if !catalog.isEmpty {
            registered[MCPToolSearchTool.name] = MCPToolSearchTool(catalog: catalog, servers: servers)
            if !order.contains(MCPToolSearchTool.name) { order.append(MCPToolSearchTool.name) }
        }
        if let a2a, !a2a.agents.isEmpty {
            let agentTools: [(A2AToolName, any ChatToolProtocol)] = [
                (.listAgents, A2AListAgentsTool(context: a2a)),
                (.callAgent, A2ACallAgentTool(context: a2a)),
                (.taskStatus, A2ATaskStatusTool(context: a2a)),
                (.cancelTask, A2ACancelTaskTool(context: a2a))
            ]
            for (name, tool) in agentTools {
                registered[name.rawValue] = tool
                if !order.contains(name.rawValue) { order.append(name.rawValue) }
            }
        }
        self.tools = registered
        self.definitionOrder = order
        self.mcpAuthorizer = mcpAuthorizer
    }

    // MARK: - Authorization

    func makeAuthorizationPlan(
        for toolCalls: [ToolCall], advertised: [ToolDefinition]? = nil
    ) -> AuthorizationPlan {
        let names = Set((advertised ?? definitions).map(\.function.name))
        return AuthorizationPlan(entries: toolCalls.map { call in
            let name = call.function.name
            let requiresAdvertisement = tools[name] is any MCPAuthorizableToolProtocol || name == MCPToolSearchTool.name
            if requiresAdvertisement && !names.contains(name) {
                return .denied(call, "Tool unavailable in this request. Use only supplied tools.")
            }
            return plannedToolCall(call)
        })
    }

    func resolveAuthorization(_ plan: AuthorizationPlan) async throws -> [AuthorizationOutcome] {
        let requests = plan.entries.compactMap { entry -> MCPToolAuthorizationRequest? in
            guard case .ask(_, _, let request) = entry else { return nil }
            return request
        }
        let decisions: [UUID: MCPToolAuthorizationDecision]
        if requests.isEmpty {
            decisions = [:]
        } else if let mcpAuthorizer {
            decisions = try await mcpAuthorizer.authorize(requests)
        } else {
            decisions = Dictionary(uniqueKeysWithValues: requests.map { ($0.id, .denyOnce) })
        }

        return plan.entries.map { entry in
            switch entry {
            case .automatic(let toolCall, let tool, let approvedByUser):
                return .authorized(AuthorizedInvocation(
                    toolCall: toolCall,
                    tool: tool,
                    approvedByUser: approvedByUser
                ))
            case .ask(let toolCall, let tool, let request):
                guard decisions[request.id]?.allowsExecution == true else {
                    return .denied(toolCall: toolCall, reason: Self.userDenialMessage)
                }
                return .authorized(AuthorizedInvocation(
                    toolCall: toolCall,
                    tool: tool,
                    approvedByUser: true
                ))
            case .denied(let toolCall, let reason):
                return .denied(toolCall: toolCall, reason: reason)
            }
        }
    }

    // MARK: - User Questions

    func isUserQuestion(_ invocation: AuthorizedInvocation) -> Bool {
        invocation.tool?.userQuestionTool != nil
    }

    /// Presents the round's question tool calls in order and returns the invocations carrying the user's reply.
    /// Only the first question of a response is presented; the rest are answered without interrupting the user.
    func answerUserQuestions(
        _ invocations: [AuthorizedInvocation],
        responder: (any UserQuestionResponding)?,
        allowance: UserQuestionAllowance
    ) async throws -> [AuthorizedInvocation] {
        var answered: [AuthorizedInvocation] = []
        for invocation in invocations {
            guard let questionTool = invocation.tool?.userQuestionTool else {
                answered.append(invocation)
                continue
            }
            let mayAsk = allowance.consume()
            guard mayAsk, let responder else {
                answered.append(invocation.replaying(mayAsk ? .unavailable : .alreadyAsked))
                continue
            }
            let content = try questionTool.userQuestion(from: invocation.toolCall.function.arguments)
            let reply = try await responder.answer(UserQuestion(
                id: UUID(),
                toolCallId: invocation.toolCall.id,
                toolName: invocation.toolCall.function.name,
                content: content
            ))
            answered.append(invocation.replaying(reply))
        }
        return answered
    }

    // MARK: - Execute

    func execute(_ invocation: AuthorizedInvocation) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        guard await invocation.permit.consume() else { throw ToolRegistryError.permitAlreadyUsed }
        guard let tool = invocation.tool else {
            return ToolExecutionResult(text: "Unknown tool: \(invocation.toolCall.function.name)")
        }
        let reply = invocation.userQuestionReply ?? .unavailable
        if let configured = tool as? ConfiguredBuiltInTool, let questionTool = configured.tool.userQuestionTool {
            return try await configured.executeUserQuestion(
                questionTool,
                arguments: invocation.toolCall.function.arguments,
                reply: reply,
                approvedByUser: invocation.approvedByUser ?? false
            )
        }
        if let questionTool = tool.userQuestionTool {
            return try await questionTool.execute(
                arguments: invocation.toolCall.function.arguments,
                reply: reply
            )
        }
        if let mcpTool = tool as? any AuthorizableToolProtocol,
           let approvedByUser = invocation.approvedByUser {
            return try await mcpTool.executeAuthorized(
                arguments: invocation.toolCall.function.arguments,
                approvedByUser: approvedByUser
            )
        }
        try Task.checkCancellation()
        return try await tool.execute(arguments: invocation.toolCall.function.arguments)
    }

    // MARK: - Factory

    static func `default`(
        webSearchEnabled: Bool = true,
        includesMemoryTools: Bool = true,
        webSearchUseCase: WebSearchUseCaseProtocol = WebSearchUseCase(),
        memoryManager: MemoryManagerProtocol? = nil,
        locationTool: GetLocationTool = GetLocationTool(),
        contactTool: LookupContactTool = LookupContactTool(),
        reminderTool: SetReminderTool = SetReminderTool(),
        getRemindersTool: GetRemindersTool = GetRemindersTool(),
        scheduledTaskStore: ScheduledTaskStore = .shared,
        a2a: A2AToolContext? = nil
    ) -> ToolRegistry {
        var tools: [any ChatToolProtocol] = [
            GetCurrentDatetimeTool(), locationTool, contactTool, reminderTool, getRemindersTool, TodosTool(),
            CronCreateTool(store: scheduledTaskStore),
            CronListTool(store: scheduledTaskStore),
            CronDeleteTool(store: scheduledTaskStore)
        ]
        if includesMemoryTools {
            let resolvedMemoryManager = memoryManager ?? MemoryManager()
            tools.append(SaveMemoryTool(memoryManager: resolvedMemoryManager))
            tools.append(DeleteMemoryTool(memoryManager: resolvedMemoryManager))
        }
        if webSearchEnabled {
            tools.append(WebSearchTool(webSearchUseCase: webSearchUseCase))
        }
        return ToolRegistry(tools: tools, a2a: a2a)
    }
}

extension ToolRegistry {
    static func isDenialResult(_ text: String) -> Bool {
        text.hasPrefix(userDenialMessage) || text.hasPrefix(policyDenialMessage)
    }
}

fileprivate extension ToolRegistry {
    enum PlannedToolCall: Sendable {
        case automatic(ToolCall, (any ChatToolProtocol)?, approvedByUser: Bool?)
        case ask(ToolCall, any ChatToolProtocol, MCPToolAuthorizationRequest)
        case denied(ToolCall, String)
    }

    static let userDenialMessage = "Tool execution was denied by the user. Do not retry this tool."
    static let policyDenialMessage = "Tool execution was denied by the user's policy. Do not retry this tool."

    func plannedToolCall(_ toolCall: ToolCall) -> PlannedToolCall {
        guard let tool = tools[toolCall.function.name] else {
            return .automatic(toolCall, nil, approvedByUser: nil)
        }
        guard let mcpTool = tool as? any AuthorizableToolProtocol else {
            return .automatic(toolCall, tool, approvedByUser: nil)
        }
        do {
            try mcpTool.validateForAuthorization(arguments: toolCall.function.arguments)
        } catch {
            return .denied(toolCall, "Error executing \(toolCall.function.name): \(error.localizedDescription)")
        }

        let metadata = mcpTool.authorizationMetadata
        switch metadata.permission {
        case .alwaysAllow:
            return .automatic(toolCall, tool, approvedByUser: false)
        case .ask:
            let request = MCPToolAuthorizationRequest(
                id: UUID(),
                toolCallId: toolCall.id,
                toolName: toolCall.function.name,
                arguments: toolCall.function.arguments,
                metadata: metadata,
                serverIconReference: mcpTool.serverIconReference
            )
            return .ask(toolCall, tool, request)
        case .deny:
            return .denied(toolCall, Self.policyDenialMessage)
        }
    }
}
