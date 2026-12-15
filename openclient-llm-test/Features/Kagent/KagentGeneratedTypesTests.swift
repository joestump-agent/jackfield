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

    // MARK: A2A server streaming over gRPC-Web

    func test_a2aService_sendStreamingMessage_runsOverGRPCWeb() async throws {
        let client = Lf_A2a_V1_A2AserviceClient(
            client: Connect.ProtocolClient(
                httpClient: URLSessionHTTPClient(),
                config: ProtocolClientConfig(host: "http://127.0.0.1:9", networkProtocol: .grpcWeb, codec: ProtoCodec())
            )
        )
        var request = Lf_A2a_V1_SendMessageRequest()
        request.message.contextID = "session-id"

        let stream = client.sendStreamingMessage()
        try stream.send(request)

        let finalResult = try await withThrowingTaskGroup(of: StreamResult<Lf_A2a_V1_StreamResponse>?.self) { group in
            group.addTask {
                for await result in stream.results() {
                    if case .complete = result {
                        return result
                    }
                }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                stream.cancel()
                return nil
            }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return try XCTUnwrap(first, "The stream must complete against a closed local port")
        }

        guard case let .complete(code, error, _) = finalResult else {
            return XCTFail("Expected a complete result, got \(finalResult)")
        }
        XCTAssertEqual(code, .unavailable)
        XCTAssertNotNil(error)
    }

    // MARK: Helpers

    @discardableResult
    private func assertRoundTrip<Message: SwiftProtobuf.Message>(
        _ message: Message,
        as type: Message.Type
    ) throws -> Message {
        let data = try message.serializedData()

        return try type.init(serializedBytes: data)
    }
}
