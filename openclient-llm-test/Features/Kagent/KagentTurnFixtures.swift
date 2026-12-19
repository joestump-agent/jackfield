//
//  KagentTurnTransportHTTPClient.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
@testable import openclient_llm

// Safety: every stored property is only read or written while holding `lock`. The callbacks and
// hooks are immutable, `@Sendable` values.
/// `HTTPClientInterface` double for a whole A2A turn: the `SendStreamingMessage` stream plus
/// the unary calls around it. The stream answers its first frame with the scripted gRPC-Web
/// frames and then either closes or stays open; each unary request is answered by the first
/// responder registered for its RPC path. No request reaches a network.
nonisolated final class KagentTurnTransportHTTPClient: HTTPClientInterface, @unchecked Sendable {
    // MARK: - Types

    typealias UnaryResponder = @Sendable (HTTPRequest<Data?>) -> HTTPResponse

    // MARK: - Properties

    private let frames: [Data]
    private let closeCode: Code
    private var responders: [String: [UnaryResponder]]
    private let lock = NSLock()
    private var requests: [HTTPRequest<Data?>] = []
    private var sentFrames: [Data] = []
    private var callbacks: ResponseCallbacks?
    private var cancelCount = 0
    private var unaryObservers: [@Sendable (HTTPRequest<Data?>) -> Void] = []

    var recordedRequests: [HTTPRequest<Data?>] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    /// The enveloped request frames the client wrote to the stream.
    var recordedFrames: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return sentFrames
    }

    var recordedCancelCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return cancelCount
    }

    /// The requests sent to one RPC, by the path suffix, for example `A2AService/CancelTask`.
    func recordedRequests(to pathSuffix: String) -> [HTTPRequest<Data?>] {
        recordedRequests.filter { $0.url.path.hasSuffix(pathSuffix) }
    }

    // MARK: - Init

    /// - parameter responses: The `StreamResponse` frames the server sends, in order.
    /// - parameter closesStream: Whether the server closes the stream after the last frame. An
    ///   open stream is a run that is still going.
    init(
        responses: [Lf_A2a_V1_StreamResponse] = [],
        closesStream: Bool = true,
        closeCode: Code = .ok
    ) {
        frames = responses.map { KagentTurnFixtures.envelope((try? $0.serializedData()) ?? Data()) }
        self.closeCode = closesStream ? closeCode : .ok
        responders = [:]
    }

    /// Answers each request whose path ends with `path` with the next response, in call order.
    func answering(_ path: String, with responses: [HTTPResponse]) {
        lock.lock()
        responders[path, default: []] += responses.map { response in { _ in response } }
        lock.unlock()
    }

    /// A gRPC-Web answer that failed, for a unary call.
    func failing(_ path: String, status: Int32) {
        answering(path, with: [KagentTransportFixtures.grpcWebFailure(status: status)])
    }

    /// Calls `observer` with every unary request, before it is answered.
    func observeUnaryRequests(_ observer: @escaping @Sendable (HTTPRequest<Data?>) -> Void) {
        lock.lock()
        unaryObservers.append(observer)
        lock.unlock()
    }

    // MARK: - HTTPClientInterface

    func unary(
        request: HTTPRequest<Data?>,
        onMetrics: @escaping @Sendable (HTTPMetrics) -> Void,
        onResponse: @escaping @Sendable (HTTPResponse) -> Void
    ) -> Cancelable {
        lock.lock()
        requests.append(request)
        let observers = unaryObservers
        let path = request.url.path
        let key = responders.keys.first { path.hasSuffix($0) }
        var responder: UnaryResponder?
        if let key, !responders[key, default: []].isEmpty {
            responder = responders[key]?.removeFirst()
        }
        lock.unlock()
        observers.forEach { $0(request) }
        onResponse(responder?(request) ?? KagentTransportFixtures.grpcWebFailure(status: 12))
        return Cancelable {}
    }

    func stream(
        request: HTTPRequest<Data?>,
        responseCallbacks: ResponseCallbacks
    ) -> RequestCallbacks<Data> {
        lock.lock()
        requests.append(request)
        callbacks = responseCallbacks
        lock.unlock()
        return RequestCallbacks(
            cancel: { [self] in
                lock.lock()
                cancelCount += 1
                lock.unlock()
            },
            sendData: { [self] frame in
                answer(frame)
            },
            sendClose: {}
        )
    }

    // MARK: - Private

    private func answer(_ frame: Data) {
        lock.lock()
        let isFirst = sentFrames.isEmpty
        sentFrames.append(frame)
        let callbacks = callbacks
        let frames = frames
        let closeCode = closeCode
        lock.unlock()
        guard isFirst, let callbacks else { return }
        callbacks.receiveResponseHeaders(["content-type": ["application/grpc-web+proto"]])
        for frame in frames {
            callbacks.receiveResponseData(frame)
        }
        let closeError: ConnectError? = closeCode == .ok ? nil : ConnectError(code: closeCode, message: "fixture")
        callbacks.receiveClose(closeCode, [:], closeError)
    }
}

// MARK: - KagentTurnFixtures

/// Recorded A2A frames, built with the generated types.
nonisolated enum KagentTurnFixtures {
    static let agentID = "kagent/coder"
    static let sessionID = "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7"
    static let taskID = "task-1"
    /// The id a test sends a turn's message under. The chat names its own messages, so a stored task
    /// holds this one and a chat can find its turn by it.
    static let messageID = "message-1"
    static func envelope(_ payload: Data) -> Data {
        let length = UInt32(payload.count).bigEndian
        return Data([0x00]) + withUnsafeBytes(of: length) { Data($0) } + payload
    }

    // MARK: Parts

    static func textPart(_ text: String) -> Lf_A2a_V1_Part {
        var part = Lf_A2a_V1_Part()
        part.text = text
        return part
    }

    /// A tool call or its result as kagent marks them: a data part with the part-type metadata.
    static func toolPart(
        type: String, name: String, callID: String = "call-1", payload: String
    ) -> Lf_A2a_V1_Part {
        var part = Lf_A2a_V1_Part()
        let fields: [String: Google_Protobuf_Value] = [
            "name": KagentTransportFixtures.text(name),
            "id": KagentTransportFixtures.text(callID),
            // The payload is JSON text, as the agent sent it.
            type == "function_call" ? "args" : "response": jsonValue(payload)
        ]
        part.data = KagentTransportFixtures.object(fields)
        var metadata = Google_Protobuf_Struct()
        metadata.fields[KagentTurnEventMapper.partTypeKey] = KagentTransportFixtures.text(type)
        part.metadata = metadata
        return part
    }

    /// A JSON value from text, or the text itself when it is not JSON.
    static func jsonValue(_ text: String) -> Google_Protobuf_Value {
        (try? Google_Protobuf_Value(jsonString: text)) ?? KagentTransportFixtures.text(text)
    }

    // MARK: Frames

    static func statusUpdate(
        _ state: Lf_A2a_V1_TaskState, taskID: String = taskID, message: String = "",
        timestamp: Date? = nil
    ) -> Lf_A2a_V1_StreamResponse {
        var response = Lf_A2a_V1_StreamResponse()
        var update = Lf_A2a_V1_TaskStatusUpdateEvent()
        update.taskID = taskID
        update.contextID = sessionID
        update.status.state = state
        if let timestamp { update.status.timestamp = Google_Protobuf_Timestamp(date: timestamp) }
        if !message.isEmpty {
            update.status.message.role = .agent
            update.status.message.messageID = "status-\(taskID)"
            update.status.message.parts = [textPart(message)]
        }
        response.payload = .statusUpdate(update)
        return response
    }

    static func artifactUpdate(
        _ parts: [Lf_A2a_V1_Part], artifactID: String = "artifact-1", taskID: String = taskID,
        append: Bool = false, lastChunk: Bool = false, metadata: Google_Protobuf_Struct? = nil
    ) -> Lf_A2a_V1_StreamResponse {
        var response = Lf_A2a_V1_StreamResponse()
        var update = Lf_A2a_V1_TaskArtifactUpdateEvent()
        update.taskID = taskID
        update.contextID = sessionID
        update.artifact = artifact(parts, id: artifactID, metadata: metadata)
        update.append = append
        update.lastChunk = lastChunk
        response.payload = .artifactUpdate(update)
        return response
    }

    static func taskSnapshot(
        state: Lf_A2a_V1_TaskState, taskID: String = taskID,
        artifacts: [Lf_A2a_V1_Artifact] = [], history: [Lf_A2a_V1_Message] = [],
        metadata: Google_Protobuf_Struct? = nil
    ) -> Lf_A2a_V1_StreamResponse {
        var response = Lf_A2a_V1_StreamResponse()
        response.payload = .task(task(
            state: state, taskID: taskID, artifacts: artifacts, history: history, metadata: metadata
        ))
        return response
    }

    static func task(
        state: Lf_A2a_V1_TaskState, taskID: String = taskID,
        artifacts: [Lf_A2a_V1_Artifact] = [], history: [Lf_A2a_V1_Message] = [],
        metadata: Google_Protobuf_Struct? = nil, statusTimestamp: Date? = nil,
        contextID: String = sessionID
    ) -> Lf_A2a_V1_Task {
        var value = Lf_A2a_V1_Task()
        value.id = taskID
        value.contextID = contextID
        value.status.state = state
        if let statusTimestamp { value.status.timestamp = Google_Protobuf_Timestamp(date: statusTimestamp) }
        value.artifacts = artifacts
        value.history = history
        if let metadata { value.metadata = metadata }
        return value
    }

    static func artifact(
        _ parts: [Lf_A2a_V1_Part], id: String, metadata: Google_Protobuf_Struct? = nil
    ) -> Lf_A2a_V1_Artifact {
        var artifact = Lf_A2a_V1_Artifact()
        artifact.artifactID = id
        artifact.parts = parts
        if let metadata { artifact.metadata = metadata }
        return artifact
    }

    // MARK: Metadata

    static func metadata(_ fields: [String: Google_Protobuf_Value]) -> Google_Protobuf_Struct {
        var metadata = Google_Protobuf_Struct()
        metadata.fields = fields
        return metadata
    }

    /// Where kagent says a message or an artifact sits on the session's timeline.
    static func timeline(_ time: String) -> Google_Protobuf_Struct {
        metadata([KagentTurnEventMapper.timelinePositionKey: KagentTransportFixtures.text(time)])
    }

    /// A task's usage as kagent's usage extension writes it. A struct holds numbers as doubles.
    static func taskUsage(input: Double, output: Double, total: Double) -> Google_Protobuf_Value {
        KagentTransportFixtures.object([
            "inputTokens": Google_Protobuf_Value(numberValue: input),
            "outputTokens": Google_Protobuf_Value(numberValue: output),
            "totalTokens": Google_Protobuf_Value(numberValue: total),
            "cachedInputTokens": Google_Protobuf_Value(numberValue: 0),
            "reasoningTokens": Google_Protobuf_Value(numberValue: 0)
        ])
    }

    /// One model call's usage as kagent writes it on the artifact the call produced.
    static func artifactUsage(prompt: Double, candidates: Double, total: Double) -> Google_Protobuf_Value {
        KagentTransportFixtures.object([
            "promptTokenCount": Google_Protobuf_Value(numberValue: prompt),
            "candidatesTokenCount": Google_Protobuf_Value(numberValue: candidates),
            "totalTokenCount": Google_Protobuf_Value(numberValue: total)
        ])
    }

    /// The stream result that maps back to `event`, so a scripted repository can speak in events.
    static func result(for event: KagentTurnEvent) -> StreamResult<Lf_A2a_V1_StreamResponse>? {
        let response: Lf_A2a_V1_StreamResponse?
        switch event {
        case .taskStarted(let id):
            response = statusUpdate(.working, taskID: id)
        case .stateChanged(let state):
            response = statusUpdate(a2aState(state), message: "")
        case .textReplaced(let id, let text):
            response = artifactUpdate([textPart(text)], artifactID: artifactID(id))
        case .textAppended(let id, let text):
            response = artifactUpdate([textPart(text)], artifactID: artifactID(id), append: true)
        case .toolCall(let activity), .toolResult(let activity):
            response = toolResponse(activity)
        case .usageReported(let usage):
            response = artifactUpdate([], artifactID: "usage", metadata: metadata([
                KagentTurnEventMapper.artifactUsageKey: artifactUsage(
                    prompt: Double(usage.promptTokens), candidates: Double(usage.completionTokens),
                    total: Double(usage.totalTokens)
                )
            ]))
        case .thoughtReplaced, .thoughtAppended, .questionAsked:
            response = humanInputResponse(for: event)
        case .finished(.interrupted), .statusTimestamp, .a2ui:
            // An interrupted turn is a stream that ended rather than a frame, and a scripted
            // stream need not speak the timestamps its statuses carry. An A2UI batch is an
            // artifact update that carries it.
            response = a2uiResponse(for: event)
        case .finished(let state):
            response = statusUpdate(a2aState(state))
        case .failed(let error):
            let code = failureCode(for: error)
            // A refused send arrives with its `ErrorInfo`, the way the server sends it.
            let details = KagentTransportFixtures.errorDetails(for: error)
            return .complete(
                code: code,
                error: ConnectError(code: code, message: "scripted", details: details),
                trailers: [:]
            )
        }
        return response.map { .message($0) }
    }

    /// The artifact a block id belongs to: one tool call or reply is one artifact.
    private static func artifactID(_ id: String) -> String { id.hasSuffix("/0") ? String(id.dropLast(2)) : id }

    /// The artifact update a tool call or its result is told with.
    private static func toolResponse(_ activity: KagentToolActivity) -> Lf_A2a_V1_StreamResponse {
        // A result is told from its call by what the event carries.
        let isResult = activity.response != nil
        return artifactUpdate(
            [toolPart(
                type: isResult ? "function_response" : "function_call", name: activity.name,
                callID: activity.callID, payload: activity.response ?? activity.arguments
            )],
            artifactID: artifactID(activity.id)
        )
    }

    private static func failureCode(for error: KagentError) -> Code {
        switch error {
        case .unavailable: .unavailable
        case .unauthenticated, .invalidConfiguration: .unauthenticated
        case .sendNotAccepted: .failedPrecondition
        default: .unknown
        }
    }

    static func a2aState(_ state: KagentTurnState) -> Lf_A2a_V1_TaskState {
        switch state {
        case .submitted: .submitted
        case .working: .working
        case .completed: .completed
        case .failed: .failed
        case .cancelled: .canceled
        case .rejected: .rejected
        case .inputRequired: .inputRequired
        case .authRequired: .authRequired
        case .interrupted, .unknown: .unspecified
        }
    }

    static func message(
        role: Lf_A2a_V1_Role, id: String, text: String, taskID: String = "", metadata: Google_Protobuf_Struct? = nil
    ) -> Lf_A2a_V1_Message {
        var message = Lf_A2a_V1_Message()
        message.messageID = id
        message.taskID = taskID
        message.contextID = sessionID
        message.role = role
        message.parts = [textPart(text)]
        if let metadata { message.metadata = metadata }
        return message
    }
}
