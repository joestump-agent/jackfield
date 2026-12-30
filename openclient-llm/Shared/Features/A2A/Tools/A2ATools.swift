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
/// sign-in decisions for them, a way to reach the repository of one agent, and the seam where the
/// question sheet plugs in for an `ask` permission.
nonisolated struct A2AToolContext: Sendable {
    /// The saved agents, in the order the catalog lists them.
    let agents: [A2AAgentRecord]
    /// The permission set for one agent, by agent id.
    let permissionFor: @Sendable (String) async -> MCPToolPermission
    /// Whether the user holds a usable sign-in for one agent.
    let isSignedIn: @Sendable (A2AAgentRecord) async -> Bool
    /// The repository that reaches one agent, by agent id.
    let repositoryFor: @Sendable (String) async throws -> any A2ARepository
    /// The seam where the question sheet plugs in: when set, an `ask` permission puts the call to
    /// the user through this closure, which answers whether the call may proceed. When it is not
    /// set — the tests' case — an `ask` permission proceeds without asking.
    let askPermission: (@Sendable (String) async throws -> Bool)?
    /// The seam where an agent's questions are presented: when set and a call's result waits on
    /// input, the agent's questions are put to the user through this closure. When it is not set —
    /// the tests' case — the questions travel only in the folded result.
    let presentInputRequired: (@Sendable (A2AToolInputRequired) async -> Void)?

    init(
        agents: [A2AAgentRecord],
        permissionFor: @escaping @Sendable (String) async -> MCPToolPermission = { _ in .ask },
        isSignedIn: @escaping @Sendable (A2AAgentRecord) async -> Bool = { _ in false },
        repositoryFor: @escaping @Sendable (String) async throws -> any A2ARepository,
        askPermission: (@Sendable (String) async throws -> Bool)? = nil,
        presentInputRequired: (@Sendable (A2AToolInputRequired) async -> Void)? = nil
    ) {
        self.agents = agents
        self.permissionFor = permissionFor
        self.isSignedIn = isSignedIn
        self.repositoryFor = repositoryFor
        self.askPermission = askPermission
        self.presentInputRequired = presentInputRequired
    }

    /// The contract resolver over a snapshot of the saved agents, with the sign-in state read for
    /// each of them before the snapshot is handed to the pure resolver.
    func makeResolver() async -> A2AToolResolver {
        var collectedPermissions: [String: MCPToolPermission] = [:]
        var collectedSignIn: [String: Bool] = [:]
        for agent in agents {
            collectedPermissions[agent.id] = await permissionFor(agent.id)
            collectedSignIn[agent.id] = await isSignedIn(agent)
        }
        let permissionByID = collectedPermissions
        let signedInByID = collectedSignIn
        return A2AToolResolver(
            agents: agents,
            permissionFor: { agentID in permissionByID[agentID] ?? .ask },
            isSignedIn: { agent in agent.authentication == .none || signedInByID[agent.id] == true }
        )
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
        do {
            let resolver = await context.makeResolver()
            return ToolExecutionResult(text: try A2AToolPayload.encode(resolver.agentsList()))
        } catch {
            return ToolExecutionResult(text: try A2AToolPayload.encode(A2AAgentsListOutput(agents: [])))
        }
    }
}

// MARK: - A2ACallAgentTool

/// `call_a2a_agent`: sends one message to a saved agent and answers with the turn's folded
/// result. A turn that waits for input answers with its questions; a wait that runs past
/// `timeoutSeconds` answers with a timeout, leaving the agent's task to a later status call.
struct A2ACallAgentTool: ChatToolProtocol {
    let context: A2AToolContext

    var definition: ToolDefinition { A2AToolDefinitions.callAgent }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        do {
            let input = try JSONDecoder().decode(A2ACallAgentInput.self, from: Data(arguments.utf8))
            let resolver = await context.makeResolver()
            let record = try resolver.resolve(agentId: input.agentId)
            let permission = await context.permissionFor(record.id)
            switch permission {
            case .alwaysAllow:
                break
            case .deny:
                throw A2AToolError.permissionDenied
            case .ask:
                if let askPermission = context.askPermission {
                    let approved = try await askPermission(record.name)
                    guard approved else { throw A2AToolError.permissionDenied }
                }
                // No question responder is wired: the call proceeds without asking. Only tests
                // reach this path; production threads the sheet through `askPermission`.
            }
            let result = try await run(record: record, input: input)
            if let inputRequired = result.inputRequired {
                // The agent waits on questions: put them to the user, so the answers can be
                // collected instead of only appearing as JSON in the folded result.
                await context.presentInputRequired?(inputRequired)
            }
            return ToolExecutionResult(text: try A2AToolPayload.encode(result))
        } catch {
            return ToolExecutionResult(text: try A2AToolPayload.encode(A2AToolResult(error: error)))
        }
    }

    // MARK: - Private

    private func run(record: A2AAgentRecord, input: A2ACallAgentInput) async throws -> A2AToolResult {
        let repository = try await context.repositoryFor(record.id)
        let request = A2ASendRequest(
            A2AMessage(
                messageID: UUID().uuidString,
                contextID: input.contextId ?? "",
                taskID: input.taskId ?? "",
                text: input.message
            )
        )
        switch input.wait {
        case .returnValue:
            let result = try await repository.sendMessage(request)
            switch result {
            case .task(let task):
                return A2AToolResult(task: task)
            case .message(let message):
                return A2AToolResult(
                    taskId: "",
                    contextId: message.contextID.isEmpty ? nil : message.contextID,
                    state: .completed,
                    finalResponse: message.text,
                    artifacts: [],
                    a2uiSurfaces: [],
                    inputRequired: nil,
                    openInAgentChat: false,
                    error: nil
                )
            }
        case .stream:
            let stream = try await repository.startTurn(request)
            return await fold(stream, timeoutSeconds: input.timeoutSeconds)
        }
    }

    /// Consumes the turn's events until it settles, and folds them into the result. A
    /// `timeoutSeconds` bound ends the wait without ending the agent's task: the model can read
    /// the task later with `a2a_task_status`.
    private func fold(_ stream: A2ATurnStream, timeoutSeconds: Int?) async -> A2AToolResult {
        guard let seconds = timeoutSeconds, seconds > 0 else {
            var events: [A2ATurnEvent] = []
            for await event in stream.events { events.append(event) }
            return A2AToolResult.fold(events)
        }
        // The turn's events race the deadline: whichever arrives first ends the wait.
        let events = A2AToolEventBox()
        let timedOut = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let gate = A2AToolRaceGate(onFinish: continuation)
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                gate.finish(timedOut: true)
            }
            Task {
                for await event in stream.events {
                    events.append(event)
                }
                gate.finish(timedOut: false)
            }
        }
        guard timedOut else {
            return A2AToolResult.fold(events.all)
        }
        stream.cancel()
        return A2AToolResult(error: A2AToolError.timeout)
    }
}

// MARK: - A2ATaskStatusTool

/// `a2a_task_status`: reads one task as it stands, without sending a message. The task input
/// names no agent, so the saved agents are asked in their catalog order and the first one that
/// answers the task reports it.
struct A2ATaskStatusTool: ChatToolProtocol {
    let context: A2AToolContext

    var definition: ToolDefinition { A2AToolDefinitions.taskStatus }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        do {
            let input = try JSONDecoder().decode(A2ATaskInput.self, from: Data(arguments.utf8))
            let result = try await readTask(input)
            return ToolExecutionResult(text: try A2AToolPayload.encode(result))
        } catch {
            return ToolExecutionResult(text: try A2AToolPayload.encode(A2AToolResult(error: error)))
        }
    }

    // MARK: - Private

    private func readTask(_ input: A2ATaskInput) async throws -> A2AToolResult {
        var lastError: (any Error)?
        for agent in context.agents {
            do {
                let repository = try await context.repositoryFor(agent.id)
                let task = try await repository.getTask(id: input.taskId, historyLength: nil)
                return A2AToolResult(task: task)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? A2AToolError.agentNotFound
    }
}

// MARK: - A2ACancelTaskTool

/// `a2a_cancel_task`: asks the agents to stop one of their tasks, and answers whether the stop
/// landed and the state the task is in. A task that already finished answers `cancelled: false`
/// with the state it finished in.
struct A2ACancelTaskTool: ChatToolProtocol {
    let context: A2AToolContext

    var definition: ToolDefinition { A2AToolDefinitions.cancelTask }

    func execute(arguments: String) async throws -> ToolExecutionResult {
        try Task.checkCancellation()
        do {
            let input = try JSONDecoder().decode(A2ATaskInput.self, from: Data(arguments.utf8))
            let output = try await cancelTask(input)
            return ToolExecutionResult(text: try A2AToolPayload.encode(output))
        } catch {
            return ToolExecutionResult(text: try A2AToolPayload.encode(A2AToolResult(error: error)))
        }
    }

    // MARK: - Private

    private func cancelTask(_ input: A2ATaskInput) async throws -> A2ACancelTaskOutput {
        var lastError: (any Error)?
        for agent in context.agents {
            do {
                let repository = try await context.repositoryFor(agent.id)
                let task = try await repository.cancelTask(id: input.taskId)
                return A2ACancelTaskOutput(task: task)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? A2AToolError.agentNotFound
    }
}

// MARK: - A2AToolPayload

/// Encodes a contract payload as the JSON text a tool answers with.
nonisolated enum A2AToolPayload {
    static func encode<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        return String(bytes: data, encoding: .utf8) ?? ""
    }
}

// MARK: - A2AToolEventBox

/// The turn's events as they arrive, shared between the collecting task and the folder.
///
/// Safety: every stored property lives in `state`, which is read and written under `lock` only.
nonisolated final class A2AToolEventBox: @unchecked Sendable {
    private final class State {
        var events: [A2ATurnEvent] = []
        let lock = NSLock()
    }

    private let state = State()

    func append(_ event: A2ATurnEvent) {
        state.lock.lock()
        state.events.append(event)
        state.lock.unlock()
    }

    var all: [A2ATurnEvent] {
        state.lock.lock()
        defer { state.lock.unlock() }
        return state.events
    }
}

// MARK: - A2AToolRaceGate

/// Hands a race's result to its continuation exactly once, so the loser of the race is silent.
nonisolated final class A2AToolRaceGate: @unchecked Sendable {
    private let continuation: CheckedContinuation<Bool, Never>
    private let lock = NSLock()
    private var wasResumed = false

    init(onFinish continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func finish(timedOut: Bool) {
        lock.lock()
        guard !wasResumed else {
            lock.unlock()
            return
        }
        wasResumed = true
        lock.unlock()
        continuation.resume(returning: timedOut)
    }
}
