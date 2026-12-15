//
//  APIClientEndpointPathTests.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/14/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class APIClientEndpointPathTests: XCTestCase {
    func test_request_versionedBaseURLAndVersionedEndpoint_sendsSingleVersionSegment() async throws {
        // Given
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let sut: any APIClientProtocol = APIClient(
            session: session, serverBaseURL: "https://example.invalid/v1", apiKey: "speech-key"
        )

        // When
        let captured: MockMultipartURLProtocol.CapturedRequest = try await sut.request(
            endpoint: "v1/mcp/server", method: .get, body: nil
        )

        // Then
        XCTAssertEqual(captured.url.absoluteString, "https://example.invalid/v1/mcp/server")
        XCTAssertEqual(captured.authorization, "Bearer speech-key")
    }

    func test_request_versionedBaseURLWithTrailingSlashAndQuery_keepsSingleVersionSegment() async throws {
        // Given
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let sut: any APIClientProtocol = APIClient(
            session: session, serverBaseURL: " https://example.invalid/proxy/V1/ ", apiKey: ""
        )

        // When
        let captured: MockMultipartURLProtocol.CapturedRequest = try await sut.request(
            endpoint: "v1/skills", method: .get, body: nil,
            queryItems: [URLQueryItem(name: "first_id", value: "abc")]
        )

        // Then
        XCTAssertEqual(captured.url.absoluteString, "https://example.invalid/proxy/V1/skills?first_id=abc")
    }

    func test_request_versionedBaseURLAndUnversionedEndpoint_appendsEndpoint() async throws {
        // Given
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let sut: any APIClientProtocol = APIClient(
            session: session, serverBaseURL: "https://example.invalid/v1", apiKey: ""
        )

        // When
        let captured: MockMultipartURLProtocol.CapturedRequest = try await sut.request(
            endpoint: "chat/completions", method: .post, body: ["model": "chat-model"]
        )

        // Then
        XCTAssertEqual(captured.url.absoluteString, "https://example.invalid/v1/chat/completions")
    }

    func test_request_unversionedBaseURLAndVersionedEndpoint_keepsEndpointVersionSegment() async throws {
        // Given
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let sut: any APIClientProtocol = APIClient(
            session: session, serverBaseURL: "https://example.invalid/proxy/", apiKey: ""
        )

        // When
        let captured: MockMultipartURLProtocol.CapturedRequest = try await sut.request(
            endpoint: "v1/memory", method: .get, body: nil
        )

        // Then
        XCTAssertEqual(captured.url.absoluteString, "https://example.invalid/proxy/v1/memory")
    }

    func test_rawDataRequest_versionedBaseURL_sendsSpeechToSingleVersionSegment() async throws {
        // Given
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let sut = APIClient(session: session, serverBaseURL: "https://example.invalid/v1", apiKey: "")

        // When
        let data = try await sut.rawDataRequest(endpoint: "v1/audio/speech", body: ["model": "tts"])

        // Then
        let captured = try JSONDecoder().decode(MockMultipartURLProtocol.CapturedRequest.self, from: data)
        XCTAssertEqual(captured.url.absoluteString, "https://example.invalid/v1/audio/speech")
    }

    func test_multipartRequest_versionedBaseURL_sendsTranscriptionToSingleVersionSegment() async throws {
        // Given
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let sut: any APIClientProtocol = APIClient(
            session: session, serverBaseURL: "https://example.invalid/v1", apiKey: ""
        )
        let file = MultipartFileData(field: "file", data: Data([0x00]), fileName: "audio.m4a", mimeType: "audio/m4a")

        // When
        let captured: MockMultipartURLProtocol.CapturedRequest = try await sut.multipartRequest(
            endpoint: "v1/audio/transcriptions", fields: ["model": "whisper"], file: file
        )

        // Then
        XCTAssertEqual(captured.url.absoluteString, "https://example.invalid/v1/audio/transcriptions")
    }

    func test_request_baseURLPathEndingLikeVersion_keepsEndpointVersionSegment() async throws {
        // Given
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let sut: any APIClientProtocol = APIClient(
            session: session, serverBaseURL: "https://example.invalid/av1", apiKey: ""
        )

        // When
        let captured: MockMultipartURLProtocol.CapturedRequest = try await sut.request(
            endpoint: "v1/search/tools", method: .get, body: nil
        )

        // Then
        XCTAssertEqual(captured.url.absoluteString, "https://example.invalid/av1/v1/search/tools")
    }

    // MARK: - Private

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockMultipartURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}
