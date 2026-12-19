//
//  ConnectKagentRepository.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf

/// The live `KagentRepository` over `KagentAPIClient`. It is the only type outside `Generated/`
/// and `KagentAPIClient` that names a generated message: everything it returns is a feature model.
nonisolated struct ConnectKagentRepository: KagentRepository {
    /// kagent serves a session list, and a context's task list, 50 at a time unless asked for
    /// more, up to 100.
    nonisolated static let sessionPageSize: Int32 = 100

    private let apiClient: KagentAPIClient
    /// The A2UI renderer capabilities, as the message metadata that carries them. Jackfield
    /// always renders A2UI, so every message it sends advertises what it supports.
    private let a2uiMetadata: Google_Protobuf_Struct

    init(apiClient: KagentAPIClient) {
        self.apiClient = apiClient
        a2uiMetadata = KagentTurnEventMapper.a2uiRendererMetadata(catalogIDs: JackfieldCatalog.catalogIDs)
    }

    // MARK: - KagentRepository

    func currentUser() async throws -> KagentUser {
        try await apiClient.currentUser()
    }

    func listAgents(namespace: String? = nil) async throws -> [KagentAgentSummary] {
        var summaries: [KagentAgentSummary] = []
        var pageToken = ""
        repeat {
            let response = try await apiClient.listAgents(namespace: namespace, page: Self.page(token: pageToken))
            summaries += response.agents.map(Self.summary(from:))
            pageToken = try Self.nextToken(response.page.nextPageToken, after: pageToken)
        } while !pageToken.isEmpty
        return summaries
    }

    func getAgent(id: String) async throws -> KagentAgentDetail {
        let reference = try Self.reference(fromAgentID: id)
        let agent = try await apiClient.getAgent(namespace: reference.namespace, name: reference.name)
        guard agent.hasRef else { throw KagentError.invalidResponse }
        let resource = agent.resource
        let spec = Self.fields(resource.value.fields["spec"])
        let template = Self.fields(spec["template"])
        let status = Self.fields(resource.value.fields["status"])
        var isReady = false
        for condition in Self.list(status["conditions"]) {
            if Self.string(Self.fields(condition)["type"]) == "Ready",
               Self.string(Self.fields(condition)["status"]) == "True" {
                isReady = true
            }
        }
        return KagentAgentDetail(
            id: Self.agentID(namespace: agent.ref.namespace, name: agent.ref.name),
            namespace: agent.ref.namespace,
            name: agent.ref.name,
            description: Self.inlineDescription(in: template),
            modelName: Self.inlineModelName(in: template),
            apiVersion: resource.apiVersion,
            kind: resource.kind,
            templateName: Self.string(Self.fields(template["ref"])["name"]),
            harnessName: Self.string(Self.fields(spec["harnessRef"])["name"]),
            preparedRevision: Self.string(status["latestSuccessfulRevision"]),
            isReady: isReady
        )
    }

    func listSessions(agentID: String? = nil) async throws -> [KagentSessionSummary] {
        let agent = try agentID.map { try Self.reference(fromAgentID: $0).resourceReference }
        var summaries: [KagentSessionSummary] = []
        var pageToken = ""
        repeat {
            var page = Self.page(token: pageToken)
            page.limit = Self.sessionPageSize
            let response = try await apiClient.listSessions(agent: agent, page: page)
            summaries += response.sessions.map(Self.summary(from:))
            pageToken = try Self.nextToken(response.page.nextPageToken, after: pageToken)
        } while !pageToken.isEmpty
        return summaries
    }

    func getSession(id: String) async throws -> KagentSessionSummary {
        Self.summary(from: try await apiClient.getSession(id: id))
    }

    func deleteSession(id: String) async throws {
        // A chat deleted while its agent is still working in it is the way to end a run that got
        // away, so the server is asked to end the turns rather than to refuse the deletion.
        try await apiClient.deleteSession(id: id, force: true)
    }

    func createSession(agentID: String, name: String = "") async throws -> KagentSessionSummary {
        let agent = try Self.reference(fromAgentID: agentID)
        let session = try await apiClient.createSession(
            agent: agent.resourceReference, requestID: UUID().uuidString, name: name
        )
        return Self.summary(from: session)
    }

    func streamTurn(
        sessionID: String, agentID: String, text: String, messageID: String
    ) async throws -> KagentTurnStream {
        let message = userMessage(sessionID: sessionID, text: text, messageID: messageID)
        return try await stream(message, agentID: agentID)
    }

    func answerQuestion(
        sessionID: String, agentID: String, request: KagentQuestionRequest, answers: [KagentQuestionAnswer]
    ) async throws -> KagentTurnStream {
        // kagent pairs answers with questions by position: a short list would answer the wrong ones.
        guard !request.taskID.isEmpty, answers.count == request.questions.count else {
            throw KagentError.unknown(code: .invalidArgument)
        }
        // An answer goes to a task the chat already has, so its message needs no id to look up.
        var message = userMessage(
            sessionID: sessionID, text: KagentQuestionAnswer.text(answers), messageID: UUID().uuidString
        )
        // The task that waits takes the answer; without it the message would open a new turn.
        message.taskID = request.taskID
        // An answer offers A2UI for the turn it resumes as much as a message that starts one.
        message.extensions = [KagentTurnEventMapper.humanInputExtensionURI, KagentTurnEventMapper.a2uiExtensionURI]
        var metadata = KagentTurnEventMapper.answerMetadata(requestID: request.id, answers: answers.map(\.values))
        metadata.fields.merge(a2uiMetadata.fields) { _, new in new }
        message.metadata = metadata
        return try await stream(message, agentID: agentID)
    }

    /// The message a turn is sent as. It names the A2UI extension and carries the renderer's
    /// capabilities, which together are what tells the agent it may answer with A2UI; an agent
    /// reads a message without the capabilities as a turn that offers none.
    private func userMessage(
        sessionID: String, text: String, messageID: String
    ) -> Lf_A2a_V1_Message {
        var message = Lf_A2a_V1_Message()
        message.messageID = messageID
        message.contextID = sessionID
        message.role = .user
        var part = Lf_A2a_V1_Part()
        part.text = text
        message.parts = [part]
        message.extensions = [KagentTurnEventMapper.a2uiExtensionURI]
        message.metadata = a2uiMetadata
        return message
    }

    private func stream(_ message: Lf_A2a_V1_Message, agentID: String) async throws -> KagentTurnStream {
        var request = Lf_A2a_V1_SendMessageRequest()
        request.tenant = agentID
        request.message = message
        let stream = try await apiClient.sendStreamingMessage(request: request)
        return KagentTurnStream(responses: stream.results(), cancel: { stream.cancel() })
    }

    func subscribeToTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnStream {
        guard !taskID.isEmpty else { throw KagentError.unknown(code: .invalidArgument) }
        var request = Lf_A2a_V1_SubscribeToTaskRequest()
        request.tenant = agentID
        request.id = taskID
        let stream = try await apiClient.subscribeToTask(request: request)
        return KagentTurnStream(responses: stream.results(), cancel: { stream.cancel() })
    }

    @discardableResult
    func cancelTurn(sessionID: String, agentID: String, taskID: String) async throws -> KagentTurnState {
        guard !taskID.isEmpty else { throw KagentError.unknown(code: .invalidArgument) }
        var request = Lf_A2a_V1_CancelTaskRequest()
        request.tenant = agentID
        request.id = taskID
        let task = try await apiClient.cancelTask(request: request)
        return KagentTurnEventMapper.state(task.status.state)
    }

    func loadTranscript(sessionID: String, agentID: String) async throws -> KagentTranscript {
        var entries: [KagentTranscriptEntry] = []
        var newestStatus: Date?
        var pageToken = ""
        repeat {
            var request = Lf_A2a_V1_ListTasksRequest()
            request.tenant = agentID
            request.contextID = sessionID
            request.pageSize = Self.sessionPageSize
            request.includeArtifacts = true
            request.pageToken = pageToken
            let response = try await apiClient.listTasks(request: request)
            for task in response.tasks {
                entries += KagentTurnEventMapper.entries(for: task)
                if let stamped = KagentTurnEventMapper.date(task.status.timestamp),
                   stamped > newestStatus ?? .distantPast {
                    newestStatus = stamped
                }
            }
            pageToken = try Self.nextToken(response.nextPageToken, after: pageToken)
        } while !pageToken.isEmpty
        return KagentTranscript(entries: entries, lastActivityAt: newestStatus)
    }

    func latestTaskStatus(sessionID: String, agentID: String, after: Date) async throws -> Date? {
        var newestStatus: Date?
        var pageToken = ""
        repeat {
            var request = Lf_A2a_V1_ListTasksRequest()
            request.tenant = agentID
            request.contextID = sessionID
            request.pageSize = Self.sessionPageSize
            request.statusTimestampAfter = Google_Protobuf_Timestamp(date: after)
            request.pageToken = pageToken
            let response = try await apiClient.listTasks(request: request)
            for task in response.tasks {
                if let stamped = KagentTurnEventMapper.date(task.status.timestamp),
                   stamped > newestStatus ?? .distantPast {
                    newestStatus = stamped
                }
            }
            pageToken = try Self.nextToken(response.nextPageToken, after: pageToken)
        } while !pageToken.isEmpty
        return newestStatus
    }

    /// The task states that say a session is not finished, one ask each: kagent's status filter
    /// takes a single state. A finished state is never asked for, because a run that ended says
    /// nothing a running indicator would show.
    private static let activeTaskStates: [Lf_A2a_V1_TaskState] = [.submitted, .working, .inputRequired]

    func activeSessions(agentID: String) async throws -> [KagentActiveSession] {
        // One state per ask, each paged like the transcript's, so a caller with many sessions is
        // not cut off at one page.
        var newestState: [String: KagentTurnState] = [:]
        var taskIDs: [String: [String]] = [:]
        for status in Self.activeTaskStates {
            var pageToken = ""
            repeat {
                var request = Lf_A2a_V1_ListTasksRequest()
                request.tenant = agentID
                request.status = status
                request.pageSize = Self.sessionPageSize
                request.historyLength = 0
                request.includeArtifacts = false
                request.pageToken = pageToken
                let response = try await apiClient.listTasks(request: request)
                for task in response.tasks {
                    Self.note(task, in: &newestState, tasks: &taskIDs)
                }
                pageToken = try Self.nextToken(response.nextPageToken, after: pageToken)
            } while !pageToken.isEmpty
        }
        // The asks run state by state, whose order carries no meaning; the sessions are named in
        // one order so that a test and the history see the same answer twice.
        return newestState
            .map { KagentActiveSession(sessionID: $0.key, state: $0.value, taskIDs: taskIDs[$0.key] ?? []) }
            .sorted { $0.sessionID < $1.sessionID }
    }

    /// One task's claim on its session, keyed by the session the task's `context_id` names. A
    /// session can hold more than one unfinished task: each one's id is kept, since a stop
    /// cancels tasks by id, and the run going on is the claim kept, because it is what the user is
    /// waiting for while a task parked on the user says less.
    private static func note(
        _ task: Lf_A2a_V1_Task, in sessions: inout [String: KagentTurnState], tasks: inout [String: [String]]
    ) {
        let state = KagentTurnEventMapper.state(task.status.state)
        // A task without a context names no session, and a state that neither runs nor waits says
        // nothing to show, whatever the server did with the filter.
        guard !task.contextID.isEmpty, state.isActive else { return }
        if !task.id.isEmpty, !(tasks[task.contextID] ?? []).contains(task.id) {
            tasks[task.contextID, default: []].append(task.id)
        }
        if let held = sessions[task.contextID], held.isRunning, !state.isRunning { return }
        sessions[task.contextID] = state
    }

    /// The repository the apps use, built from the configured server and the signed-in session.
    /// - throws: `KagentError.invalidConfiguration` when no server URL is configured or valid.
    @MainActor static func live(
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        authManager: KagentAuthManager = .shared
    ) throws -> ConnectKagentRepository {
        ConnectKagentRepository(apiClient: try KagentAPIClient(
            serverURL: settingsManager.getKagentServerConfiguration().serverURL,
            tokenProvider: authManager
        ))
    }

    // MARK: - Agent references

    /// `namespace/name`, the form every service and the A2A tenant use for an agent.
    static func agentID(namespace: String, name: String) -> String {
        "\(namespace)/\(name)"
    }

    private struct Reference {
        let namespace: String
        let name: String

        var resourceReference: Kagent_Api_V1_ResourceReference {
            var reference = Kagent_Api_V1_ResourceReference()
            reference.namespace = namespace
            reference.name = name
            return reference
        }
    }

    private static func reference(fromAgentID agentID: String) throws -> Reference {
        let parts = agentID.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            throw KagentError.unknown(code: .invalidArgument)
        }
        return Reference(namespace: String(parts[0]), name: String(parts[1]))
    }

    // MARK: - Mapping

    private static func summary(from agent: Kagent_Api_V1_Agent) -> KagentAgentSummary {
        let template = Self.fields(Self.fields(agent.resource.value.fields["spec"])["template"])
        return KagentAgentSummary(
            id: agentID(namespace: agent.ref.namespace, name: agent.ref.name),
            namespace: agent.ref.namespace,
            name: agent.ref.name,
            description: inlineDescription(in: template),
            modelName: inlineModelName(in: template)
        )
    }

    // MARK: - StructuredObject readers

    /// An agent's template description and model exist only when the template is inline.
    private static func inlineDescription(in template: [String: Google_Protobuf_Value]) -> String? {
        string(fields(template["inline"])["description"])
    }

    private static func inlineModelName(in template: [String: Google_Protobuf_Value]) -> String? {
        string(fields(fields(template["inline"])["modelConfig"])["name"])
    }

    private static func fields(_ value: Google_Protobuf_Value?) -> [String: Google_Protobuf_Value] {
        guard case .structValue(let object)? = value?.kind else { return [:] }
        return object.fields
    }

    private static func list(_ value: Google_Protobuf_Value?) -> [Google_Protobuf_Value] {
        guard case .listValue(let list)? = value?.kind else { return [] }
        return list.values
    }

    private static func string(_ value: Google_Protobuf_Value?) -> String? {
        guard case .stringValue(let text)? = value?.kind, !text.isEmpty else { return nil }
        return text
    }

    // MARK: - Paging

    private static func page(token: String) -> Kagent_Api_V1_PageRequest {
        var page = Kagent_Api_V1_PageRequest()
        page.pageToken = token
        return page
    }

    /// A next token equal to the one just sent would re-read the same page forever.
    private static func nextToken(_ next: String, after current: String) throws -> String {
        guard next.isEmpty || next != current else { throw KagentError.invalidResponse }
        return next
    }
}

private extension ConnectKagentRepository {
    // MARK: - Session mapping

    private static func summary(from session: Kagent_Api_V1_Session) -> KagentSessionSummary {
        KagentSessionSummary(
            id: session.id,
            agentID: session.hasAgent && !session.agent.ref.name.isEmpty
                ? agentID(namespace: session.agent.ref.namespace, name: session.agent.ref.name)
                : nil,
            name: session.name,
            state: state(from: session.state),
            operation: operation(from: session.operation),
            updatedAt: session.hasUpdatedAt ? session.updatedAt.date : nil,
            failureMessage: session.hasFailure && !session.failure.message.isEmpty
                ? session.failure.message
                : nil
        )
    }

    private static func state(from state: Kagent_Api_V1_RuntimeState) -> KagentSessionState {
        switch state {
        case .creating: .creating
        case .ready: .ready
        case .suspended: .suspended
        case .failed: .failed
        case .deleting: .deleting
        case .deleted: .deleted
        case .unspecified, .UNRECOGNIZED: .unknown
        }
    }

    /// An unspecified operation means the server announced none, which reads the same as none.
    private static func operation(
        from operation: Kagent_Api_V1_RuntimeOperation
    ) -> KagentSessionOperation {
        switch operation {
        case .create: .create
        case .suspend: .suspend
        case .resume: .resume
        case .delete: .delete
        case .revert: .revert
        case .none, .unspecified: .noOperation
        case .UNRECOGNIZED: .unknown
        }
    }
}
