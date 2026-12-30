//
//  A2AErrorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AErrorTests: XCTestCase {
    // MARK: - Tests — JSON-RPC codes

    func test_init_jsonRPCCode_mapsEveryCodeTheSpecificationNames() {
        // Given
        let expectations: [(code: Int, error: A2AError)] = [
            (-32001, .taskNotFound),
            (-32002, .taskNotCancelable),
            (-32003, .unsupportedOperation),
            (-32004, .unsupportedOperation),
            (-32005, .contentTypeNotSupported),
            (-32006, .invalidResponse),
            (-32007, .unsupportedOperation),
            (-32008, .unsupportedOperation),
            (-32009, .protocolVersionNotSupported),
            (-32700, .invalidResponse),
            (-32600, .invalidResponse),
            (-32601, .unsupportedOperation),
            (-32602, .invalidParameters),
            (-32603, .serverError)
        ]

        // Then
        for expectation in expectations {
            XCTAssertEqual(A2AError(jsonRPCCode: expectation.code), expectation.error, "\(expectation.code)")
        }
    }

    func test_init_jsonRPCCodeUndefinedBySpecification_staysUnrecognised() {
        // When
        let insideRange = A2AError(jsonRPCCode: -32042)
        let outsideRange = A2AError(jsonRPCCode: 7)

        // Then
        XCTAssertEqual(insideRange, .unrecognisedError(code: -32042))
        XCTAssertEqual(outsideRange, .unrecognisedError(code: 7))
    }

    // MARK: - Tests — HTTP status

    func test_httpStatus_mapsStatusesToWhatTheyMean() {
        // Given
        let expectations: [(status: Int, error: A2AError)] = [
            (401, .authenticationRequired),
            (403, .permissionDenied),
            (408, .transportFailure),
            (429, .transportFailure),
            (500, .transportFailure),
            (503, .transportFailure),
            (400, .httpStatus(code: 400)),
            (404, .httpStatus(code: 404)),
            (405, .httpStatus(code: 405)),
            (415, .httpStatus(code: 415))
        ]

        // Then
        for expectation in expectations {
            XCTAssertEqual(A2AError.http(status: expectation.status), expectation.error, "\(expectation.status)")
        }
    }

    func test_httpStatus_notFoundForAgentCard_isAgentCardNotFound() {
        // When
        let forCard = A2AError.http(status: 404, isAgentCardRequest: true)
        let forTask = A2AError.http(status: 404)

        // Then
        XCTAssertEqual(forCard, .agentCardNotFound)
        XCTAssertEqual(forTask, .httpStatus(code: 404))
    }

    // MARK: - Tests — Transport

    func test_transport_connectionFailure_isRetryableTransportFailure() {
        // When
        let offline = A2AError.transport(URLError(.notConnectedToInternet))
        let dropped = A2AError.transport(URLError(.networkConnectionLost))
        let timedOut = A2AError.transport(URLError(.timedOut))

        // Then
        XCTAssertEqual(offline as? A2AError, .transportFailure)
        XCTAssertEqual(dropped as? A2AError, .transportFailure)
        XCTAssertEqual(timedOut as? A2AError, .transportFailure)
        XCTAssertTrue((offline as? A2AError)?.isRetryable ?? false)
    }

    func test_transport_cancelledRequest_handsTheCancellationOn() {
        // When
        let urlCancelled = A2AError.transport(URLError(.cancelled))
        let taskCancelled = A2AError.transport(CancellationError())

        // Then
        XCTAssertEqual((urlCancelled as? URLError)?.code, .cancelled)
        XCTAssertTrue(taskCancelled is CancellationError)
    }

    func test_transport_anA2AErrorTheTransportChose_isKept() {
        // When: the authenticated transport refuses a request it has no credential for.
        let refused = A2AError.transport(A2AError.authenticationRequired)

        // Then: the caller sees a sign-in problem, not a retryable connection failure.
        XCTAssertEqual(refused as? A2AError, .authenticationRequired)
        XCTAssertFalse((refused as? A2AError)?.isRetryable ?? true)
    }

    // MARK: - Tests — Messages

    func test_isRetryable_onlyTransportFailure() {
        // Given
        let errors: [A2AError] = [
            .taskNotFound, .taskNotCancelable, .unsupportedOperation, .contentTypeNotSupported,
            .invalidParameters, .authenticationRequired, .permissionDenied, .protocolVersionNotSupported,
            .serverError, .unrecognisedError(code: -32042), .httpStatus(code: 400), .invalidResponse,
            .invalidURL, .agentCardNotFound, .unsupportedInterface, .timedOut
        ]

        // Then
        for error in errors {
            XCTAssertFalse(error.isRetryable, "\(error)")
        }
        XCTAssertTrue(A2AError.transportFailure.isRetryable)
    }

    func test_errorDescription_everyCaseHasTheAppsOwnMessage() {
        // Given
        let errors: [A2AError] = [
            .taskNotFound, .taskNotCancelable, .unsupportedOperation, .contentTypeNotSupported,
            .invalidParameters, .authenticationRequired, .permissionDenied, .protocolVersionNotSupported,
            .serverError, .unrecognisedError(code: -32042), .transportFailure, .httpStatus(code: 502),
            .invalidResponse, .invalidURL, .agentCardNotFound, .unsupportedInterface, .timedOut
        ]

        // Then
        for error in errors {
            let description = error.errorDescription
            XCTAssertFalse(description?.isEmpty ?? true, "\(error)")
        }
    }

    /// The `error` object of a JSON-RPC failure response, which is what the client decodes.
    private static func failure(in body: Data) throws -> A2AWireFailure {
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try JSONDecoder().decode(A2AWireFailure.self, from: try JSONSerialization.data(withJSONObject: response["error"] ?? [:]))
    }

    func test_error_refusalDetail_underAnotherCode_doesNotRefineIt() throws {
        // Given: the detail of a refused send, beside the code of invalid parameters.
        let body = Data(A2AFixtures.sendNotAccepted(retryAfterMs: "100")
            .replacingOccurrences(of: "-32004", with: "-32602").utf8)

        // When
        let error = try Self.failure(in: body).error

        // Then: only the code of a refused send is refined by it.
        XCTAssertEqual(error, .invalidParameters)
    }

    func test_error_refusalDetail_underItsOwnCode_isSendNotAccepted() throws {
        // When
        let body = Data(A2AFixtures.sendNotAccepted(retryAfterMs: "100").utf8)
        let error = try Self.failure(in: body).error

        // Then
        XCTAssertEqual(error, .sendNotAccepted(retryAfter: 0.1))
    }

    func test_error_mappedFromServerFailure_carriesNoneOfItsText() throws {
        // Given
        let body = Data(#"{"code": -32001, "message": "server detail", "data": "server detail"}"#.utf8)

        // When
        let error = try JSONDecoder().decode(A2AWireFailure.self, from: body).error

        // Then
        // The error holds a case and nothing else: there is nowhere for the server's text to be.
        XCTAssertEqual(error, .taskNotFound)
        XCTAssertFalse(String(describing: error).contains("server detail"))
        XCTAssertFalse(error.errorDescription?.contains("server detail") ?? true)
    }
}
