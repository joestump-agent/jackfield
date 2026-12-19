//
//  KagentAPIClient.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf

/// The typed boundary over kagent's gRPC-Web API. It builds the Connect clients from the
/// configured server URL, attaches the bearer token through `KagentAuthInterceptor`, applies the
/// timeout, and turns a failed answer into `KagentError`. It knows RPCs and message types, not
/// feature models.
nonisolated struct KagentAPIClient: Sendable {
    /// The A2A protocol version kagent speaks; sent on every A2A call as the kagent console does.
    nonisolated static let a2aVersion = "1.0"

    /// The kagent A2A extensions this client reads, activated on every A2A call. A turn sent
    /// without the human-in-the-loop extension parks with its question as bare prose and no
    /// request to answer, and reading it again later does not bring the request back.
    nonisolated static let a2aExtensions = [
        KagentTurnEventMapper.humanInputExtensionURI,
        KagentTurnEventMapper.taskUsageKey
    ]

    /// The headers of every A2A call.
    nonisolated static let a2aHeaders: Headers = [
        "a2a-version": [a2aVersion],
        "a2a-extensions": [a2aExtensions.joined(separator: ", ")]
    ]

    /// The server-streamed turn as Connect exposes it.
    typealias A2ATurnStream = any ServerOnlyAsyncStreamInterface<
        Lf_A2a_V1_SendMessageRequest, Lf_A2a_V1_StreamResponse
    >

    /// The server-streamed updates of a task the client attaches to again.
    typealias A2ATaskStream = any ServerOnlyAsyncStreamInterface<
        Lf_A2a_V1_SubscribeToTaskRequest, Lf_A2a_V1_StreamResponse
    >

    /// The base URL with the `/api` suffix removed: Connect appends `/api/<Service>/<Method>`.
    let baseURL: URL

    private let client: any ProtocolClientInterface
    private let streamClient: any ProtocolClientInterface

    /// - parameter serverURL: The configured server URL. A trailing slash or a pasted `/api`
    ///   suffix is removed; anything without an `http` or `https` scheme and a host is rejected.
    /// - throws: `KagentError.invalidConfiguration` when no request could be built.
    init(
        serverURL: String,
        tokenProvider: any KagentAccessTokenProvider,
        httpClient: (any HTTPClientInterface)? = nil
    ) throws {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KagentError.invalidConfiguration(.missingServerURL) }
        guard let baseURL = try? KagentServerAddress.normalizedBaseURL(from: trimmed) else {
            throw KagentError.invalidConfiguration(.invalidServerURL)
        }
        self.baseURL = baseURL
        client = KagentConnectClientFactory.makeClient(
            baseURL: baseURL, tokenProvider: tokenProvider, httpClient: httpClient
        )
        // A turn runs for as long as the agent works, so the stream has no timeout: Connect
        // would otherwise cancel an open stream when it elapsed.
        streamClient = KagentConnectClientFactory.makeClient(
            baseURL: baseURL, tokenProvider: tokenProvider, httpClient: httpClient, timeout: nil
        )
    }

    /// Builds the client over Connect clients the caller supplies, so tests can script answers.
    init(baseURL: URL, client: any ProtocolClientInterface, streamClient: (any ProtocolClientInterface)? = nil) {
        self.baseURL = baseURL
        self.client = client
        self.streamClient = streamClient ?? client
    }

    // MARK: - SystemService

    /// `kagent.api.v1.SystemService/GetCurrentUser`: the signed-in principal, from the claims
    /// kagent read out of the token.
    func currentUser() async throws -> KagentUser {
        let response = try unwrap(from:
            await Kagent_Api_V1_SystemServiceClient(client: client)
                .getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())
        )
        return KagentPrincipalResolver.principal(from: response.claims.fields)
    }

    // MARK: - AgentService

    /// `kagent.api.v1.AgentService/ListAgents`. A limit of `0` asks kagent for every agent.
    func listAgents(
        namespace: String? = nil, page: Kagent_Api_V1_PageRequest? = nil
    ) async throws -> Kagent_Api_V1_ListAgentsResponse {
        var request = Kagent_Api_V1_ListAgentsRequest()
        request.namespace = namespace ?? ""
        if let page { request.page = page }
        return try await unwrap(
            from: Kagent_Api_V1_AgentServiceClient(client: client).listAgents(request: request)
        )
    }

    /// `kagent.api.v1.AgentService/GetAgent`.
    func getAgent(namespace: String, name: String) async throws -> Kagent_Api_V1_Agent {
        var request = Kagent_Api_V1_GetAgentRequest()
        request.ref.namespace = namespace
        request.ref.name = name
        let response: Kagent_Api_V1_GetAgentResponse = try await unwrap(
            from: Kagent_Api_V1_AgentServiceClient(client: client).getAgent(request: request)
        )
        guard response.hasAgent else { throw KagentError.invalidResponse }
        return response.agent
    }

    // MARK: - SessionService

    /// `kagent.api.v1.SessionService/ListSessions`. kagent pages sessions at 50 unless the
    /// request asks for fewer or more, up to 100.
    func listSessions(
        agent: Kagent_Api_V1_ResourceReference? = nil, page: Kagent_Api_V1_PageRequest? = nil
    ) async throws -> Kagent_Api_V1_ListSessionsResponse {
        var request = Kagent_Api_V1_ListSessionsRequest()
        if let agent { request.agent = agent }
        if let page { request.page = page }
        return try await unwrap(
            from: Kagent_Api_V1_SessionServiceClient(client: client).listSessions(request: request)
        )
    }

    /// `kagent.api.v1.SessionService/GetSession`.
    func getSession(id: String) async throws -> Kagent_Api_V1_Session {
        var request = Kagent_Api_V1_GetSessionRequest()
        request.sessionID = id
        let response: Kagent_Api_V1_GetSessionResponse = try await unwrap(
            from: Kagent_Api_V1_SessionServiceClient(client: client).getSession(request: request)
        )
        guard response.hasSession else { throw KagentError.invalidResponse }
        return response.session
    }

    /// `kagent.api.v1.SessionService/CreateSession`. `requestID` is the idempotency key: a retry
    /// that sends it again returns the session the first attempt created.
    func createSession(
        agent: Kagent_Api_V1_ResourceReference, requestID: String, name: String
    ) async throws -> Kagent_Api_V1_Session {
        var request = Kagent_Api_V1_CreateSessionRequest()
        request.agent = agent
        request.requestID = requestID
        request.name = name
        let response: Kagent_Api_V1_CreateSessionResponse = try await unwrap(
            from: Kagent_Api_V1_SessionServiceClient(client: client).createSession(request: request)
        )
        guard response.hasSession else { throw KagentError.invalidResponse }
        return response.session
    }

    /// `kagent.api.v1.SessionService/DeleteSession`. With `force` the server ends the session's
    /// ongoing turns instead of refusing while turns are active.
    func deleteSession(id: String, force: Bool) async throws {
        var request = Kagent_Api_V1_DeleteSessionRequest()
        request.sessionID = id
        request.force = force
        let _: Kagent_Api_V1_DeleteSessionResponse = try await unwrap(
            from: Kagent_Api_V1_SessionServiceClient(client: client).deleteSession(request: request)
        )
    }

    // MARK: - A2A

    /// `lf.a2a.v1.A2AService/SendStreamingMessage`, one server-streamed turn. A failure to
    /// start the stream, including a signed-out refusal, arrives in the results as
    /// `.complete(code:error:trailers:)` rather than being thrown.
    func sendStreamingMessage(
        request: Lf_A2a_V1_SendMessageRequest
    ) async throws -> A2ATurnStream {
        let stream = await Lf_A2a_V1_A2AserviceClient(client: streamClient).sendStreamingMessage(
            headers: Self.a2aHeaders
        )
        try stream.send(request)
        return stream
    }

    /// `lf.a2a.v1.A2AService/SubscribeToTask`: the updates of a task that is still running,
    /// starting with a snapshot of the task. Like a turn's stream it has no deadline, and a
    /// refusal, such as a task that has already ended, arrives in the results.
    func subscribeToTask(request: Lf_A2a_V1_SubscribeToTaskRequest) async throws -> A2ATaskStream {
        let stream = await Lf_A2a_V1_A2AserviceClient(client: streamClient).subscribeToTask(
            headers: ["a2a-version": [Self.a2aVersion]]
        )
        try stream.send(request)
        return stream
    }

    /// `lf.a2a.v1.A2AService/CancelTask`: stops the agent's run for a task on the server.
    func cancelTask(request: Lf_A2a_V1_CancelTaskRequest) async throws -> Lf_A2a_V1_Task {
        try await unwrap(
            from: await Lf_A2a_V1_A2AserviceClient(client: client).cancelTask(
                request: request, headers: Self.a2aHeaders
            )
        )
    }

    /// `lf.a2a.v1.A2AService/ListTasks`: the stored tasks of a context, with their artifacts.
    func listTasks(request: Lf_A2a_V1_ListTasksRequest) async throws -> Lf_A2a_V1_ListTasksResponse {
        try await unwrap(
            from: await Lf_A2a_V1_A2AserviceClient(client: client).listTasks(
                request: request, headers: Self.a2aHeaders
            )
        )
    }

    // MARK: - Errors

    /// Returns the message of a unary answer, or the typed error for a refusal or a failure.
    /// `result` decides: an interceptor refusal completes with `code == .ok`.
    private func unwrap<Output: ProtobufMessage>(from response: ResponseMessage<Output>) throws -> Output {
        switch response.result {
        case .success(let message):
            return message
        case .failure(let error):
            throw KagentError(connectError: error, responseCode: response.code)
        }
    }
}
