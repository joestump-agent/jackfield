//
//  A2ATaskTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2ATaskTests: XCTestCase {
    // MARK: - Tests — Task state

    func test_init_wireName_everyStateRoundTrips() {
        // Given
        let states: [A2ATaskState] = [
            .unspecified, .submitted, .working, .completed, .failed, .canceled, .inputRequired, .rejected, .authRequired
        ]

        // Then
        for state in states {
            XCTAssertEqual(A2ATaskState(wireName: state.wireName), state)
        }
        XCTAssertEqual(A2ATaskState.working.wireName, "TASK_STATE_WORKING")
    }

    func test_init_wireNameUnknown_readsAsUnspecified() {
        // When
        let state = A2ATaskState(wireName: "TASK_STATE_PAUSED")

        // Then
        XCTAssertEqual(state, .unspecified)
    }

    func test_state_helpers_followTheSpecification() {
        // Then
        for state in [A2ATaskState.completed, .failed, .canceled, .rejected] {
            XCTAssertTrue(state.isTerminal, "\(state)")
            XCTAssertTrue(state.isSettled, "\(state)")
        }
        for state in [A2ATaskState.inputRequired, .authRequired] {
            XCTAssertFalse(state.isTerminal, "\(state)")
            XCTAssertTrue(state.isWaitingForUser, "\(state)")
            XCTAssertTrue(state.isSettled, "\(state)")
        }
        for state in [A2ATaskState.submitted, .working] {
            XCTAssertTrue(state.isRunning, "\(state)")
            XCTAssertFalse(state.isSettled, "\(state)")
        }
        XCTAssertFalse(A2ATaskState.unspecified.isSettled)
    }

    func test_role_wireName_roundTripsAndUnknownIsUnspecified() {
        // Then
        XCTAssertEqual(A2ARole(wireName: "ROLE_USER"), .user)
        XCTAssertEqual(A2ARole(wireName: "ROLE_AGENT"), .agent)
        XCTAssertEqual(A2ARole(wireName: "ROLE_OTHER"), .unspecified)
        XCTAssertEqual(A2ARole.agent.wireName, "ROLE_AGENT")
    }

    // MARK: - Tests — Parts

    func test_part_wire_everyKind_mapsToItsFeatureModel() throws {
        // Given
        let parts = try JSONDecoder().decode([A2AWire.Part].self, from: Data(A2AFixtures.everyPartJSON.utf8))

        // When
        let mapped = parts.compactMap(A2APart.init(wire:))

        // Then
        XCTAssertEqual(mapped.count, 4)
        guard mapped.count == 4 else {
            return XCTFail("Expected 4 mapped parts, got \(mapped.count)")
        }
        XCTAssertEqual(
            mapped[0],
            .text(A2ATextPart(text: "Hello", mediaType: "text/plain", metadata: ["kind": .string("prose")]))
        )
        XCTAssertEqual(
            mapped[1],
            .file(A2AFilePart(
                content: .url("https://files.example.com/map.png"),
                filename: "map.png", mediaType: "image/png", metadata: [:]
            ))
        )
        XCTAssertEqual(
            mapped[2],
            .file(A2AFilePart(
                content: .bytes(Data("Hello".utf8)), filename: "notes.txt", mediaType: "text/plain", metadata: [:]
            ))
        )
        XCTAssertEqual(
            mapped[3],
            .data(A2ADataPart(
                data: .object(["origin": .object(["lat": .number(37.422)])]),
                mediaType: "application/geo+json",
                metadata: [:]
            ))
        )
        XCTAssertEqual(mapped[0].text, "Hello")
        XCTAssertNil(mapped[1].text)
    }

    func test_part_wire_bytesThatAreNotBase64_andPartsWithoutContent_areDropped() throws {
        // Given
        let parts = try JSONDecoder().decode([A2AWire.Part].self, from: Data(A2AFixtures.everyPartJSON.utf8))

        // Then
        // The fixture holds six parts: one text, one URL, two raw, one empty, one data.
        XCTAssertEqual(parts.count, 6)
        XCTAssertNil(A2APart(wire: parts[3]))
        XCTAssertNil(A2APart(wire: parts[4]))
    }

    func test_part_featureToWire_andBack_isTheSamePart() {
        // Given
        let parts: [A2APart] = [
            .text(A2ATextPart(text: "Hi", mediaType: "text/plain", metadata: [:])),
            .file(A2AFilePart(
                content: .bytes(Data([0xFF, 0x00])),
                filename: "a.bin", mediaType: "application/octet-stream", metadata: [:]
            )),
            .file(A2AFilePart(
                content: .url("https://example.com/b.png"), filename: "", mediaType: "image/png",
                metadata: ["k": .bool(true)]
            )),
            .data(A2ADataPart(data: .array([.number(1), .null]), mediaType: "application/json", metadata: [:]))
        ]

        // Then
        for part in parts {
            let wire = A2AWire.Part(part)
            XCTAssertEqual(A2APart(wire: wire), part)
        }
    }

    // MARK: - Tests — Timestamps

    func test_timestamp_wireString_withAndWithoutFraction_isRead() throws {
        // When
        let whole = try XCTUnwrap(A2ATimestamp.date(from: "2025-10-28T10:30:00Z"))
        let fractional = try XCTUnwrap(A2ATimestamp.date(from: "2025-10-28T10:30:00.123Z"))
        let notATime = A2ATimestamp.date(from: "yesterday")

        // Then
        XCTAssertEqual(whole.timeIntervalSince1970, 1_761_647_400, accuracy: 1)
        XCTAssertEqual(fractional.timeIntervalSince(whole), 0.123, accuracy: 0.001)
        XCTAssertNil(notATime)
    }

    func test_timestamp_wireStringFromADate_isUTCWholeSeconds() throws {
        // Given
        let date = try XCTUnwrap(A2ATimestamp.date(from: "2025-10-28T10:30:00Z"))

        // When
        let wire = A2ATimestamp.wireString(from: date)

        // Then
        XCTAssertEqual(wire, "2025-10-28T10:30:00Z")
    }

    // MARK: - Tests — Messages

    func test_message_wire_absentFields_readAsEmpty() {
        // Given
        let wire = A2AWire.Message(
            messageId: "m1", contextId: nil, taskId: nil, role: "ROLE_AGENT", parts: [], metadata: nil,
            extensions: nil, referenceTaskIds: nil
        )

        // When
        let message = A2AMessage(wire: wire)

        // Then
        XCTAssertEqual(message, A2AMessage(
            messageID: "m1", contextID: "", taskID: "", role: .agent, parts: [], metadata: [:], extensions: [],
            referenceTaskIDs: []
        ))
    }

    func test_message_featureToWire_leavesEmptyFieldsOut() throws {
        // Given
        let message = A2AMessage(messageID: "m1", contextID: "c1", text: "Hello")

        // When
        let data = try JSONEncoder().encode(A2AWire.Message(message))
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        // Then
        assertJSONStringsEqual(json, A2AFixtures.userMessageJSON)
    }

    // MARK: - Tests — Requests

    func test_sendParameters_request_omitsWhatIsDefault() throws {
        // Given
        let request = A2ASendRequest(A2AMessage(messageID: "m1", contextID: "c1", text: "Hello"))

        // When
        let json = try Self.json(A2AWire.SendParameters(request, tenant: nil))

        // Then
        assertJSONStringsEqual(json, A2AFixtures.sendParametersRequestDefault)
    }

    func test_sendParameters_tenantAndConfiguration_areSent() throws {
        // Given
        var configuration = A2ASendRequest.Configuration()
        configuration.acceptedOutputModes = ["text/plain"]
        configuration.returnImmediately = true
        let request = A2ASendRequest(
            A2AMessage(messageID: "m1", contextID: "c1", taskID: "t1", text: "Hello"), configuration: configuration
        )

        // When
        let json = try Self.json(A2AWire.SendParameters(request, tenant: "acme"))

        // Then
        assertJSONStringsEqual(json, A2AFixtures.sendParametersWithTenantAndConfiguration)
    }

    func test_listTasksParameters_query_isSentInCamelCase() throws {
        // Given
        var query = A2ATaskQuery()
        query.contextID = "c1"
        query.status = .working
        query.pageSize = 50
        query.historyLength = 0
        query.statusTimestampAfter = Date(timeIntervalSince1970: 1_761_647_400)
        query.includeArtifacts = false

        // When
        let parameters = A2AWire.ListTasksParameters(query, tenant: "acme", pageToken: "cursor")
        let json = try Self.json(parameters)

        // Then
        assertJSONStringsEqual(json, A2AFixtures.listTasksParameters)
    }

    func test_listTasksParameters_withArtifacts_sendsTheFlagTrue() throws {
        // Given
        var query = A2ATaskQuery()
        query.contextID = "c1"
        query.status = .working
        query.pageSize = 50
        query.historyLength = 0
        query.statusTimestampAfter = Date(timeIntervalSince1970: 1_761_647_400)
        // includeArtifacts keeps its default of true.

        // When
        let parameters = A2AWire.ListTasksParameters(query, tenant: "acme", pageToken: "cursor")
        let json = try Self.json(parameters)

        // Then
        // The flag is sent as true rather than omitted: the server reads a missing field as false
        // and would strip the artifacts that carry an agent's whole reply.
        assertJSONStringsEqual(json, A2AFixtures.listTasksParametersWithArtifacts)
    }

    // MARK: - Private

    private func assertJSONStringsEqual(
        _ actual: String,
        _ expected: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            let actualJSON = try Self.canonicalJSON(actual)
            let expectedJSON = try Self.canonicalJSON(expected)
            let message = [
                "actual: \(actual)",
                "expected: \(expected)"
            ].joined(separator: "\n")
            XCTAssertEqual(actualJSON, expectedJSON, message, file: file, line: line)
        } catch {
            XCTFail(
                "Failed to compare JSON strings: \(error)\nactual: \(actual)\nexpected: \(expected)",
                file: file,
                line: line
            )
        }
    }

    private static func json<T: Encodable>(_ value: T) throws -> String {
        try XCTUnwrap(String(data: try JSONEncoder().encode(value), encoding: .utf8))
    }

    private static func canonicalJSON(_ string: String) throws -> String {
        let object = try JSONSerialization.jsonObject(with: Data(string.utf8))
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }
}
