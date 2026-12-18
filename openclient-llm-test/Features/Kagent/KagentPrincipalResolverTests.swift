//
//  KagentPrincipalResolverTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import SwiftProtobuf
import XCTest
@testable import openclient_llm

@MainActor
final class KagentPrincipalResolverTests: XCTestCase {
    // MARK: - Tests

    func test_resolve_serverAnswersCurrentUser_returnsPrincipalFromClaims() async throws {
        // Given
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.grpcWebOK(Self.principalResponse()) }])
        let client = makeClient(http: http)

        // When
        let principal = try await KagentPrincipalResolver.resolve(client: client)

        // Then
        XCTAssertEqual(principal, KagentPrincipal(id: "user-1", label: "joe"))
        let request = try XCTUnwrap(http.recordedRequests.first)
        XCTAssertEqual(
            request.url.absoluteString,
            "https://kagent.test/api/kagent.api.v1.SystemService/GetCurrentUser"
        )
    }

    func test_resolve_serverRejectsToken_throwsSignInRequired() async {
        // Given
        let http = MockKagentHTTPClient([{ _ in MockKagentHTTPClient.response(status: 401) }])
        let client = makeClient(http: http)

        // When / Then
        do {
            _ = try await KagentPrincipalResolver.resolve(client: client)
            XCTFail("Expected the rejection to throw")
        } catch {
            XCTAssertEqual(error as? KagentAuthError, .signInRequired)
        }
    }

    func test_resolve_serverUnavailable_throwsPrincipalUnavailableWithoutPayload() async {
        // Given
        let http = MockKagentHTTPClient([{ _ in
            MockKagentHTTPClient.response(status: 503, message: Data("secret".utf8))
        }])
        let client = makeClient(http: http)

        // When / Then
        do {
            _ = try await KagentPrincipalResolver.resolve(client: client)
            XCTFail("Expected the failure to throw")
        } catch let error as KagentAuthError {
            XCTAssertEqual(error, .principalUnavailable)
            XCTAssertFalse(error.localizedDescription.contains("secret"))
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func test_resolve_requestFailedBeforeAnyAnswer_throwsServerUnreachable() async {
        // Given: no HTTP status came back, which the transport reports with the loading failure as the cause
        let http = MockKagentHTTPClient([{ _ in
            HTTPResponse(
                code: .unavailable,
                headers: [:],
                message: nil,
                trailers: [:],
                error: ConnectError(code: .unavailable, message: nil, exception: URLError(.cannotFindHost)),
                tracingInfo: nil
            )
        }])
        let client = makeClient(http: http)

        // When / Then
        do {
            _ = try await KagentPrincipalResolver.resolve(client: client)
            XCTFail("Expected the failure to throw")
        } catch let error as KagentAuthError {
            XCTAssertEqual(error, .serverUnreachable)
            XCTAssertTrue(error.localizedDescription.contains("server URL"), "The message names what to check.")
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func test_principalFromClaims_prefersHandleThenNameThenEmailThenSubject() {
        // Given
        func label(_ claims: [String: String]) -> String {
            KagentPrincipalResolver.principal(from: claims.mapValues(Self.string)).label
        }

        // Then
        XCTAssertEqual(label(["email": "joe@example.com", "sub": "user-1"]), "joe@example.com")
        XCTAssertEqual(label(["name": "Joe Stump", "email": "joe@example.com"]), "Joe Stump")
        XCTAssertEqual(label(["preferred_username": "joe", "name": "Joe Stump"]), "joe")
        XCTAssertEqual(label(["sub": "user-1"]), "user-1")
        XCTAssertEqual(label([:]), "")
    }

    // MARK: - Private

    private func makeClient(http: some HTTPClientInterface) -> ProtocolClient {
        ProtocolClient(
            httpClient: http,
            config: ProtocolClientConfig(
                host: "https://kagent.test/api",
                networkProtocol: .grpcWeb,
                codec: ProtoCodec()
            )
        )
    }

    nonisolated private static func principalResponse() -> Kagent_Api_V1_GetCurrentUserResponse {
        var response = Kagent_Api_V1_GetCurrentUserResponse()
        response.claims.fields = [
            "sub": string("user-1"),
            "email": string("joe@example.com"),
            "preferred_username": string("joe")
        ]
        return response
    }

    nonisolated private static func string(_ value: String) -> Google_Protobuf_Value {
        var field = Google_Protobuf_Value()
        field.stringValue = value
        return field
    }
}
