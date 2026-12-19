//
//  KagentTransportFixtures.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
@testable import openclient_llm

/// Generated kagent messages and gRPC-Web bodies shared by the transport tests. A test builds a
/// message with the generated type, serializes it, and a double returns it as the server would.
nonisolated enum KagentTransportFixtures {
    static let serverURL = "https://kagent.test"
    static let agentPath = "/kagent.api.v1.AgentService"
    static let sessionPath = "/kagent.api.v1.SessionService"

    // MARK: - Bodies

    /// A gRPC-Web answer that failed: one trailers-only frame carrying the status.
    static func grpcWebFailure(status: Int32, message: String = "server detail") -> HTTPResponse {
        let trailers = Data("grpc-status: \(status)\r\ngrpc-message: \(message)\r\n".utf8)
        let frame = Data([0x80]) + withUnsafeBytes(of: UInt32(trailers.count).bigEndian) { Data($0) } + trailers
        return MockKagentHTTPClient.response(status: 200, message: frame)
    }

    /// A gRPC-Web answer whose trailers frame is cut short, as a dropped connection leaves it.
    static func grpcWebWithTruncatedTrailers(_ message: some Message) -> HTTPResponse {
        let body = MockKagentHTTPClient.grpcWebOK(message).message ?? Data()
        return MockKagentHTTPClient.response(status: 200, message: body.prefix(body.count - 3))
    }

    // MARK: - Send refusals

    /// The gRPC-Web failure a refused send closes the stream with: a failed precondition carrying
    /// kagent's `ErrorInfo`. A busy session names the pause it asked for; a session that is not
    /// ready refuses with the same status and reason, and asks for no particular pause.
    static func sendRefusalConnectError(retryAfter: TimeInterval?) -> ConnectError {
        ConnectError(
            code: .failedPrecondition,
            message: "server detail",
            details: [sendRefusalDetail(retryAfter: retryAfter)]
        )
    }

    /// The error details a scripted refusal repeats, so the double's stream ends with the same
    /// `ErrorInfo` the server attaches to a refused send. Other failures name nothing.
    static func errorDetails(for error: KagentError) -> [ConnectError.Detail] {
        guard case .sendNotAccepted(let retryAfter) = error else { return [] }
        return [sendRefusalDetail(retryAfter: retryAfter)]
    }

    /// The `ErrorInfo` detail of a refused send, as kagent sends it.
    static func sendRefusalDetail(retryAfter: TimeInterval?) -> ConnectError.Detail {
        var info = KagentErrorInfo()
        info.reason = KagentErrorInfo.unsupportedOperationReason
        info.domain = KagentErrorInfo.a2aProtocolDomain
        if let retryAfter {
            info.metadata[KagentErrorInfo.reasonKey] = KagentErrorInfo.sendNotAcceptedReason
            info.metadata[KagentErrorInfo.retryAfterKey] = String(Int(retryAfter * 1000))
        }
        return ConnectError.Detail(type: KagentErrorInfo.protoMessageName, payload: try? info.serializedData())
    }

    // MARK: - Clients

    /// A Connect client over a double, configured the way `KagentConnectClientFactory` configures the
    /// client kagent calls go through.
    static func makeClient(
        httpClient: any HTTPClientInterface,
        tokenProvider: any KagentAccessTokenProvider,
        timeout: TimeInterval? = KagentConnectClientFactory.timeout
    ) -> ProtocolClient {
        ProtocolClient(
            httpClient: KagentWholeBodyHTTPClient(underlying: httpClient),
            config: ProtocolClientConfig(
                host: "https://kagent.test/api",
                networkProtocol: .grpcWeb,
                codec: ProtoCodec(),
                timeout: timeout,
                interceptors: [KagentAuthInterceptor.factory(
                    tokenProvider: tokenProvider, allowedOrigin: "https://kagent.test"
                )]
            )
        )
    }

    // MARK: - Messages

    static func text(_ value: String) -> Google_Protobuf_Value {
        var field = Google_Protobuf_Value()
        field.stringValue = value
        return field
    }

    static func object(_ fields: [String: Google_Protobuf_Value]) -> Google_Protobuf_Value {
        var field = Google_Protobuf_Value()
        field.structValue = Google_Protobuf_Struct(fields: fields)
        return field
    }

    static func array(_ values: [Google_Protobuf_Value]) -> Google_Protobuf_Value {
        var field = Google_Protobuf_Value()
        field.listValue = Google_Protobuf_ListValue(values: values)
        return field
    }

    /// `ListAgents` answers: empty, or holding the agents a test names.
    static func agentsResponse(_ agents: [Kagent_Api_V1_Agent] = []) -> Kagent_Api_V1_ListAgentsResponse {
        var response = Kagent_Api_V1_ListAgentsResponse()
        response.agents = agents
        return response
    }

    /// An `Agent` as kagent serializes it: the custom resource under `value`.
    static func agent(
        namespace: String = "kagent",
        name: String = "coder",
        inlineDescription: String? = nil,
        inlineModelName: String? = nil,
        templateName: String? = nil,
        harnessName: String = "default",
        latestSuccessfulRevision: String? = "sha-1",
        ready: Bool? = true
    ) -> Kagent_Api_V1_Agent {
        var template: [String: Google_Protobuf_Value] = [:]
        if let templateName {
            template["ref"] = object(["name": text(templateName)])
        } else {
            var inline: [String: Google_Protobuf_Value] = [:]
            if let inlineDescription { inline["description"] = text(inlineDescription) }
            if let inlineModelName { inline["modelConfig"] = object(["name": text(inlineModelName)]) }
            template["inline"] = object(inline)
        }
        var status: [String: Google_Protobuf_Value] = ["latestSuccessfulRevision": text(latestSuccessfulRevision ?? "")]
        if let ready {
            status["conditions"] = array([object(["type": text("Ready"), "status": text(ready ? "True" : "False")])])
        }
        var agent = Kagent_Api_V1_Agent()
        agent.ref.namespace = namespace
        agent.ref.name = name
        agent.resource.apiVersion = "kagent.dev/v1alpha3"
        agent.resource.kind = "Agent"
        agent.resource.value = Google_Protobuf_Struct(fields: [
            "spec": object(["template": object(template), "harnessRef": object(["name": text(harnessName)])]),
            "status": object(status)
        ])
        return agent
    }

    static func session(
        id: String = "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7",
        agentNamespace: String = "kagent",
        agentName: String = "coder",
        name: String = "Drafting",
        state: Kagent_Api_V1_RuntimeState = .ready,
        operation: Kagent_Api_V1_RuntimeOperation = .none,
        updatedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
        failureMessage: String = ""
    ) -> Kagent_Api_V1_Session {
        var session = Kagent_Api_V1_Session()
        session.id = id
        session.creator = "user-1"
        session.agent.ref.namespace = agentNamespace
        session.agent.ref.name = agentName
        session.agent.uid = "uid-1"
        session.name = name
        session.state = state
        session.operation = operation
        session.updatedAt = Google_Protobuf_Timestamp(date: updatedAt)
        if !failureMessage.isEmpty {
            session.failure.reason = "RuntimeFailed"
            session.failure.message = failureMessage
        }
        return session
    }

    /// The protobuf message inside the enveloped request body a double recorded.
    static func requestMessage<Output: Message>(_ request: HTTPRequest<Data?>, as type: Output.Type) throws -> Output {
        let body = try body(of: request)
        return try Output(serializedBytes: body.dropFirst(5))
    }

    private static func body(of request: HTTPRequest<Data?>) throws -> Data {
        guard let body = request.message, body.count > 5 else { throw KagentError.invalidResponse }
        return body
    }
}
