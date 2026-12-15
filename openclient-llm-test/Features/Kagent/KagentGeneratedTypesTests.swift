//
//  KagentGeneratedTypesTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Connect
import SwiftProtobuf
import XCTest
@testable import openclient_llm

@MainActor
final class KagentGeneratedTypesTests: XCTestCase {
    // MARK: Request round-trips

    func test_systemService_getCurrentUserRequest_roundTrips() throws {
        let request = Kagent_Api_V1_GetCurrentUserRequest()

        try assertRoundTrip(request, as: Kagent_Api_V1_GetCurrentUserRequest.self)
    }

    func test_agentService_listAgentsRequest_roundTrips() throws {
        var request = Kagent_Api_V1_ListAgentsRequest()
        request.namespace = "default"
        request.page.limit = 25

        let decoded = try assertRoundTrip(request, as: Kagent_Api_V1_ListAgentsRequest.self)

        XCTAssertEqual(decoded.namespace, "default")
        XCTAssertEqual(decoded.page.limit, 25)
    }

    func test_agentTemplateService_listAgentTemplatesRequest_roundTrips() throws {
        var request = Kagent_Api_V1_ListAgentTemplatesRequest()
        request.namespace = "kagent"

        let decoded = try assertRoundTrip(request, as: Kagent_Api_V1_ListAgentTemplatesRequest.self)

        XCTAssertEqual(decoded.namespace, "kagent")
    }

    func test_harnessService_listHarnessesRequest_roundTrips() throws {
        var request = Kagent_Api_V1_ListHarnessesRequest()
        request.namespace = "kagent"

        let decoded = try assertRoundTrip(request, as: Kagent_Api_V1_ListHarnessesRequest.self)

        XCTAssertEqual(decoded.namespace, "kagent")
    }

    func test_sessionService_createSessionRequest_roundTrips() throws {
        var agent = Kagent_Api_V1_ResourceReference()
        agent.namespace = "default"
        agent.name = "assistant"
        var request = Kagent_Api_V1_CreateSessionRequest()
        request.agent = agent
        request.requestID = "request-id"
        request.name = "Planning"

        let decoded = try assertRoundTrip(request, as: Kagent_Api_V1_CreateSessionRequest.self)

        XCTAssertEqual(decoded.agent.name, "assistant")
        XCTAssertEqual(decoded.requestID, "request-id")
        XCTAssertEqual(decoded.name, "Planning")
    }

    func test_modelService_listModelConfigsRequest_roundTrips() throws {
        let request = Kagent_Api_V1_ListModelConfigsRequest()

        try assertRoundTrip(request, as: Kagent_Api_V1_ListModelConfigsRequest.self)
    }

    func test_a2aService_sendMessageRequest_roundTrips() throws {
        var message = Lf_A2a_V1_Message()
        message.messageID = "message-id"
        message.contextID = "session-id"
        var request = Lf_A2a_V1_SendMessageRequest()
        request.message = message

        let decoded = try assertRoundTrip(request, as: Lf_A2a_V1_SendMessageRequest.self)

        XCTAssertEqual(decoded.message.messageID, "message-id")
        XCTAssertEqual(decoded.message.contextID, "session-id")
    }

    func test_a2aService_streamResponse_roundTripsPayloadAndState() throws {
        var task = Lf_A2a_V1_Task()
        task.id = "task-id"
        task.contextID = "context-id"
        var status = Lf_A2a_V1_TaskStatus()
        status.state = .inputRequired
        task.status = status
        var response = Lf_A2a_V1_StreamResponse()
        response.task = task

        let decoded = try assertRoundTrip(response, as: Lf_A2a_V1_StreamResponse.self)

        guard case let .task(decodedTask) = decoded.payload else {
            return XCTFail("Expected the task payload, got \(String(describing: decoded.payload))")
        }
        XCTAssertEqual(decodedTask.id, "task-id")
        XCTAssertEqual(decodedTask.status.state, .inputRequired)
    }

    func test_a2aService_part_roundTripsOneofContent() throws {
        var part = Lf_A2a_V1_Part()
        part.content = .url("https://example.com/file")

        let decoded = try assertRoundTrip(part, as: Lf_A2a_V1_Part.self)

        XCTAssertEqual(decoded.content, .url("https://example.com/file"))
    }

    // MARK: A2A server streaming

    func test_a2aService_streamingRPCs_exposeServerOnlyStreams() {
        // Creating a stream opens no request; only `send` does, so this stays off the network.
        let client: Lf_A2a_V1_A2AserviceClientInterface = makeA2AClient()

        let sendStream: any ServerOnlyAsyncStreamInterface<
            Lf_A2a_V1_SendMessageRequest, Lf_A2a_V1_StreamResponse
        > = client.sendStreamingMessage(headers: [:])
        sendStream.cancel()

        let subscribeStream: any ServerOnlyAsyncStreamInterface<
            Lf_A2a_V1_SubscribeToTaskRequest, Lf_A2a_V1_StreamResponse
        > = client.subscribeToTask(headers: [:])
        subscribeStream.cancel()
    }

    // MARK: Wire layout

    func test_sessionService_createSessionRequest_matchesProtoFieldNumbers() throws {
        // `agent` (field 5) wraps `ResourceReference.name` (field 2); `request_id` is field 3 and `name` field 4.
        var agent = Kagent_Api_V1_ResourceReference()
        agent.name = "a"
        var request = Kagent_Api_V1_CreateSessionRequest()
        request.agent = agent
        request.requestID = "r"
        request.name = "n"

        let data = try request.serializedData()

        XCTAssertEqual(
            Array(data),
            [0x1A, 0x01, 0x72, 0x22, 0x01, 0x6E, 0x2A, 0x03, 0x12, 0x01, 0x61]
        )
    }

    // MARK: Helpers

    private func makeA2AClient() -> Lf_A2a_V1_A2AserviceClientInterface {
        Lf_A2a_V1_A2AserviceClient(
            client: Connect.ProtocolClient(
                httpClient: URLSessionHTTPClient(),
                config: ProtocolClientConfig(
                    host: "https://kagent.invalid", networkProtocol: .grpcWeb, codec: ProtoCodec()
                )
            )
        )
    }

    @discardableResult
    private func assertRoundTrip<Message: SwiftProtobuf.Message>(
        _ message: Message,
        as type: Message.Type
    ) throws -> Message {
        let data = try message.serializedData()

        return try type.init(serializedBytes: data)
    }
}
