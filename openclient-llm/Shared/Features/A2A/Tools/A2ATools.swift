//
//  A2ATools.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2AToolContext

/// The dependencies the four A2A tools are built from: the saved agents, the permission and
/// sign-in decisions for them, a way to reach the repository of one agent, and the two things only
/// the user can answer.
nonisolated struct A2AToolContext: Sendable {
    /// The saved agents, in the order the catalog lists them.
    let agents: [A2AAgentRecord]
    /// The permission set for one agent, by agent id.
    let permissionFor: @Sendable (String) async -> MCPToolPermission
    /// Whether the user holds a usable sign-in for one agent.
    let isSignedIn: @Sendable (A2AAgentRecord) async -> Bool
    /// The repository that reaches one agent, by agent id.
    let repositoryFor: @Sendable (String) async throws -> any A2ARepository
    /// Puts an `ask` permission to the user, by the agent's name, and answers whether the call may
    /// proceed. Without it nobody can be asked, and an `ask` permission is refused.
    let askPermission: (@Sendable (String) async throws -> Bool)?
    /// Puts an agent's questions to the user, with the agent's name, and answers with one answer
    /// per question. Without it the questions are only reported in the result.
    let answerQuestions: (@Sendable (String, A2AToolInputRequired) async throws -> [KagentQuestionAnswer])?
    /// Which agent runs the tasks this chat started.
    let taskLedger: A2AToolTaskLedger

    init(
        agents: [A2AAgentRecord],
        permissionFor: @escaping @Sendable (String) async -> MCPToolPermission = { _ in .ask },
        isSignedIn: @escaping @Sendable (A2AAgentRecord) async -> Bool = { _ in false },
        repositoryFor: @escaping @Sendable (String) async throws -> any A2ARepository,
        askPermission: (@Sendable (String) async throws -> Bool)? = nil,
        answerQuestions: (@Sendable (String, A2AToolInputRequired) async throws -> [KagentQuestionAnswer])? = nil,
        taskLedger: A2AToolTaskLedger = A2AToolTaskLedger()
    ) {
        self.agents = agents
        self.permissionFor = permissionFor
        self.isSignedIn = isSignedIn
        self.repositoryFor = repositoryFor
        self.askPermission = askPermission
        self.answerQuestions = answerQuestions
        self.taskLedger = taskLedger
    }

    /// The agent a tool may contact, decided before any network call: it is saved, its permission
    /// allows it, and the user holds the sign-in it needs.
    /// - parameter isAllowed: Whether the user already allowed the call this one follows up on, so
    ///   an `ask` permission is not asked again.
    func authorize(agentID: String, isAllowed: Bool = false) async throws -> A2AAgentRecord {
        guard let saved = agents.record(named: agentID) else { throw A2AToolError.agentNotFound }
        let permission = await permissionFor(saved.id)
        let hasSignIn = await isSignedIn(saved)
        let resolver = A2AToolResolver(
            agents: [saved], permissionFor: { _ in permission }, isSignedIn: { _ in hasSignIn }
        )
        let record = try resolver.resolve(agentId: agentID)
        if permission == .ask, !isAllowed {
            guard let askPermission, try await askPermission(record.name) else {
                throw A2AToolError.permissionDenied
            }
        }
        return record
    }

    /// The one agent a status or cancel call may contact. The call names a task and no agent, so
    /// the agent is the one that task was started with, or the only one saved. A task id is never
    /// tried on one agent after another.
    func authorizeAgent(for input: A2ATaskInput) async throws -> A2AAgentRecord {
        if let entry = taskLedger.entry(for: input) {
            if let contextID = input.contextId, !contextID.isEmpty, let known = entry.contextID, contextID != known {
                throw A2AToolError.invalidArguments(argument: "contextId")
            }
            return try await authorize(agentID: entry.agentID, isAllowed: entry.isAllowed)
        }
        guard agents.count == 1, let only = agents.first else { throw A2AToolError.agentNotFound }
        return try await authorize(agentID: only.id)
    }
}

// MARK: - A2AListAgentsTool

/// `list_a2a_agents`: local catalog discovery. It answers the saved agents with their skills and
/// their permission, and it contacts no agent.
struct A2AListAgentsTool: ChatToolProtocol {
    let context: A2AToolContext

    var definition: ToolDefinition { A2AToolDefinitions.listAgents }

    var isAvailableForAdvertisement: Bool { !context.agents.isEmpty }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        var permissions: [String: MCPToolPermission] = [:]
        for agent in context.agents { permissions[agent.id] = await context.permissionFor(agent.id) }
        let resolver = A2AToolResolver(
            agents: context.agents, permissionFor: { [permissions] in permissions[$0] ?? .ask }
        )
        return ToolExecutionResult(text: try A2AToolPayload.encode(resolver.agentsList()))
    }
}

// MARK: - A2ACallAgentTool

/// `call_a2a_agent`: sends one message to a saved agent and answers with the turn's result. When
/// the agent stops to ask, the user answers in the question sheet and the task goes on with the
/// answers.
struct A2ACallAgentTool: ChatToolProtocol {
    /// The most times one call puts an agent's questions to the user.
    static let maximumQuestionRounds = 10

    let context: A2AToolContext

    var definition: ToolDefinition { A2AToolDefinitions.callAgent }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        do {
            let input = try JSONDecoder().decode(A2ACallAgentInput.self, from: Data(arguments.utf8))
            let record = try await context.authorize(agentID: input.agentId)
            let result = try await run(record: record, input: input)
            return ToolExecutionResult(text: try A2AToolPayload.encode(result))
        } catch {
            return ToolExecutionResult(text: try A2AToolPayload.encode(A2AToolResult(error: error)))
        }
    }

    // MARK: - Private

    private func run(record: A2AAgentRecord, input: A2ACallAgentInput) async throws -> A2AToolResult {
        let turn = A2AToolTurn(
            repository: try await context.repositoryFor(record.id),
            wait: input.wait,
            timeoutSeconds: input.timeoutSeconds
        )
        var result = try await turn.run(A2AMessage(
            messageID: UUID().uuidString,
            contextID: input.contextId ?? "",
            taskID: input.taskId ?? "",
            text: input.message
        ))
        context.taskLedger.note(result, agentID: record.id)
        var answered: Set<String> = []
        while let request = result.inputRequired, result.error == nil, let answerQuestions = context.answerQuestions,
              answered.count < Self.maximumQuestionRounds, answered.insert(request.requestId).inserted {
            do {
                let answers = try await answerQuestions(record.name, request)
                result = try await turn.run(Self.message(answering: request, with: answers, in: result))
            } catch {
                // The task still waits at the agent, so its ids stay in the answer.
                return A2AToolResult(error: error, taskId: result.taskId, contextId: result.contextId)
            }
            context.taskLedger.note(result, agentID: record.id)
        }
        return result
    }

    /// The message that continues a waiting task with the user's answers, as the agent chat sends it.
    private static func message(
        answering request: A2AToolInputRequired, with answers: [KagentQuestionAnswer], in result: A2AToolResult
    ) -> A2AMessage {
        A2AMessage(
            messageID: UUID().uuidString,
            contextID: result.contextId ?? "",
            taskID: result.taskId,
            text: KagentQuestionAnswer.text(answers),
            metadata: KagentTurnEventMapper.answerMetadata(
                requestID: request.requestId, answers: answers.map(\.values)
            ),
            extensions: [KagentTurnEventMapper.humanInputExtensionURI]
        )
    }
}

// MARK: - A2ATaskStatusTool

/// `a2a_task_status`: reads one task as it stands, from the agent that runs it and without sending
/// a message.
struct A2ATaskStatusTool: ChatToolProtocol {
    let context: A2AToolContext

    var definition: ToolDefinition { A2AToolDefinitions.taskStatus }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try await A2ATaskInput.withDecoded(arguments) { input in
            let record = try await context.authorizeAgent(for: input)
            let repository = try await context.repositoryFor(record.id)
            let result = A2AToolResult(task: try await repository.getTask(id: input.taskId, historyLength: nil))
            context.taskLedger.note(result, agentID: record.id)
            return try A2AToolPayload.encode(result)
        }
    }
}

// MARK: - A2ACancelTaskTool

/// `a2a_cancel_task`: asks the agent that runs a task to stop it, and answers whether the task is
/// cancelled and the state it is in.
struct A2ACancelTaskTool: ChatToolProtocol {
    let context: A2AToolContext

    var definition: ToolDefinition { A2AToolDefinitions.cancelTask }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try await A2ATaskInput.withDecoded(arguments) { input in
            let record = try await context.authorizeAgent(for: input)
            let repository = try await context.repositoryFor(record.id)
            let task: A2ATask
            do {
                task = try await repository.cancelTask(id: input.taskId)
            } catch A2AError.taskNotCancelable {
                // The task had already ended. The refusal does not say how, so the task is read.
                task = try await repository.getTask(id: input.taskId, historyLength: nil)
            }
            return try A2AToolPayload.encode(A2ACancelTaskOutput(task: task))
        }
    }
}

private extension A2ATaskInput {
    /// Runs a tool that takes a task, and answers a failure as a result that names that task.
    @MainActor
    static func withDecoded(
        _ arguments: String, run: (A2ATaskInput) async throws -> String
    ) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        var input: A2ATaskInput?
        do {
            let decoded = try JSONDecoder().decode(A2ATaskInput.self, from: Data(arguments.utf8))
            input = decoded
            return ToolExecutionResult(text: try await run(decoded))
        } catch {
            let result = A2AToolResult(error: error, taskId: input?.taskId ?? "", contextId: input?.contextId)
            return ToolExecutionResult(text: try A2AToolPayload.encode(result))
        }
    }
}
