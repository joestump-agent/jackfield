//
//  GetLocationToolTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class GetLocationToolTests: XCTestCase {
    func test_definition_isFunctionWithNoRequiredParameters() {
        // Given
        let sut = GetLocationTool()

        // When
        let definition = sut.definition

        // Then
        XCTAssertEqual(definition.type, "function")
        XCTAssertEqual(definition.function.name, "get_location")
        XCTAssertEqual(definition.function.parameters.type, "object")
        XCTAssertTrue(definition.function.parameters.properties.isEmpty)
        XCTAssertTrue(definition.function.parameters.required.isEmpty)
    }

    func test_isAvailableForAdvertisement_reflectsInjectedPermissionState() {
        // Given / When / Then
        XCTAssertTrue(GetLocationTool(isAuthorized: { true }).isAvailableForAdvertisement)
        XCTAssertFalse(GetLocationTool(isAuthorized: { false }).isAvailableForAdvertisement)
    }

    func test_execute_returnsCoordinatesAccuracyAndPlaceName() async throws {
        // Given
        let provider = MockDeviceLocationProvider(snapshot: DeviceLocationSnapshot(
            latitude: 47.6062, longitude: -122.3321, horizontalAccuracy: 10.4,
            placeName: "Seattle, Washington, United States"
        ))
        let sut = GetLocationTool(locationProvider: provider)

        // When
        let result = try await sut.execute(arguments: "{}")

        // Then
        XCTAssertTrue(result.isEphemeral)
        XCTAssertTrue(result.text.contains("47.606200, -122.332100"))
        XCTAssertTrue(result.text.contains("(±10 m)"))
        XCTAssertTrue(result.text.contains("Seattle, Washington, United States"))
    }

    func test_execute_withoutPlaceNameOrAccuracy_keepsSingleCoordinateLine() async throws {
        // Given
        let provider = MockDeviceLocationProvider(snapshot: DeviceLocationSnapshot(
            latitude: 1.5, longitude: -2.5, horizontalAccuracy: -1, placeName: nil
        ))
        let sut = GetLocationTool(locationProvider: provider)

        // When
        let result = try await sut.execute(arguments: "{}")

        // Then
        XCTAssertTrue(result.isEphemeral)
        XCTAssertTrue(result.text.contains("1.500000, -2.500000"))
        XCTAssertFalse(result.text.contains("±"))
        XCTAssertEqual(result.text.components(separatedBy: "\n").count, 1)
    }

    func test_execute_whenProviderFails_propagatesError() async throws {
        // Given
        let provider = MockDeviceLocationProvider(
            snapshot: DeviceLocationSnapshot(
                latitude: 0, longitude: 0, horizontalAccuracy: -1, placeName: nil
            ),
            failure: .notAuthorized
        )
        let sut = GetLocationTool(locationProvider: provider)

        // When / Then
        do {
            _ = try await sut.execute(arguments: "{}")
            XCTFail("Expected the provider error to propagate")
        } catch {
            guard case DeviceLocationError.notAuthorized = error else {
                XCTFail("Expected notAuthorized, got \(error)")
                return
            }
        }
    }

    func test_execute_toolRoundMarksLocationResultEphemeralInTranscript() async throws {
        // Given
        let toolCall = ToolCall(
            id: "call_1", type: "function",
            function: ToolCallFunction(name: "get_location", arguments: "{}")
        )
        let provider = MockDeviceLocationProvider(snapshot: DeviceLocationSnapshot(
            latitude: 47.6062, longitude: -122.3321, horizontalAccuracy: 10,
            placeName: "Seattle, Washington, United States"
        ))
        let registry = ToolRegistry(tools: [GetLocationTool(locationProvider: provider)])
        let seqRepo = SequentialMockRepo(responses: [
            makeToolCallResponse(toolCalls: [toolCall]),
            makeStopResponse(content: "You are in Seattle."),
        ])
        let seqSut = AgentStreamUseCase(repository: seqRepo)

        // When
        var transcriptMessages: [ChatMessage] = []
        let stream = seqSut.execute(
            messages: [ChatMessage(role: .user, content: "Where am I?")],
            model: "gpt-4",
            parameters: .default,
            toolRegistry: registry
        )
        for try await event in stream {
            if case .transcriptAppended(let messages) = event { transcriptMessages.append(contentsOf: messages) }
        }

        // Then
        let toolMessage = try XCTUnwrap(transcriptMessages.first { $0.role == .tool })
        XCTAssertEqual(toolMessage.toolName, "get_location")
        XCTAssertEqual(toolMessage.isEphemeralToolResult, true)
        XCTAssertTrue(toolMessage.content.contains("47.606200, -122.332100"))
        XCTAssertTrue(toolMessage.content.contains("Seattle, Washington, United States"))
        let masked = ChatMessage.maskingEphemeralResults(in: [toolMessage])
        XCTAssertEqual(masked.first?.content, ChatMessage.ephemeralResultPlaceholder)
    }

    // MARK: - Helpers

    private func makeStopResponse(content: String) -> ChatCompletionResponse {
        let message = ChatCompletionResponse.Message(
            role: "assistant", content: content, reasoningContent: nil, images: nil, toolCalls: nil
        )
        return ChatCompletionResponse(
            id: "resp-stop",
            choices: [ChatCompletionResponse.Choice(message: message, finishReason: "stop")],
            usage: nil
        )
    }

    private func makeToolCallResponse(toolCalls: [ToolCall]) -> ChatCompletionResponse {
        let message = ChatCompletionResponse.Message(
            role: "assistant", content: nil, reasoningContent: nil, images: nil, toolCalls: toolCalls
        )
        return ChatCompletionResponse(
            id: "resp-tool",
            choices: [ChatCompletionResponse.Choice(message: message, finishReason: "tool_calls")],
            usage: nil
        )
    }
}

// MARK: - MockDeviceLocationProvider

private struct MockDeviceLocationProvider: DeviceLocationProviding {
    var snapshot: DeviceLocationSnapshot
    var failure: DeviceLocationError?

    func requestCurrentLocation() async throws -> DeviceLocationSnapshot {
        if let failure { throw failure }
        return snapshot
    }
}
