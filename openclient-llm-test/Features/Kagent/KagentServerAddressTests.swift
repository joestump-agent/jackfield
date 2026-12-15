//
//  KagentServerAddressTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class KagentServerAddressTests: XCTestCase {
    // MARK: - Tests — base URL

    func test_normalizedBaseURL_trimsAndDropsTrailingSlashAndAPISuffix() throws {
        // When
        let plain = try KagentServerAddress.normalizedBaseURL(from: " https://kagent.test/ ")
        let withAPI = try KagentServerAddress.normalizedBaseURL(from: "https://kagent.test/api/")
        let withPort = try KagentServerAddress.normalizedBaseURL(from: "http://localhost:8080/prefix/api")

        // Then
        XCTAssertEqual(plain.absoluteString, "https://kagent.test")
        XCTAssertEqual(withAPI.absoluteString, "https://kagent.test")
        XCTAssertEqual(withPort.absoluteString, "http://localhost:8080/prefix")
    }

    func test_normalizedBaseURL_escapedPath_keepsItsEscapes() throws {
        // When
        let space = try KagentServerAddress.normalizedBaseURL(from: "https://kagent.test/a%20b/api/")
        let percent = try KagentServerAddress.normalizedBaseURL(from: "https://kagent.test/100%25")
        let accent = try KagentServerAddress.normalizedBaseURL(from: "https://kagent.test/caf\u{E9}")

        // Then
        XCTAssertEqual(space.absoluteString, "https://kagent.test/a%20b")
        XCTAssertEqual(percent.absoluteString, "https://kagent.test/100%25")
        XCTAssertEqual(accent.absoluteString, "https://kagent.test/caf%C3%A9")
    }

    func test_normalizedBaseURL_invalidValues_throwsInvalidServerURL() {
        // Given
        let values = [
            "", "kagent.test", "ftp://kagent.test", "https://", "https://kag ent.test",
            "https://user@kagent.test", "https://user:secret@kagent.test"
        ]

        // Then
        for value in values {
            XCTAssertThrowsError(try KagentServerAddress.normalizedBaseURL(from: value), "\"\(value)\"") { error in
                XCTAssertEqual(error as? KagentAuthError, .invalidServerURL)
            }
        }
    }

    // MARK: - Tests — API host

    func test_apiHost_appendsAPISegment() throws {
        // Given
        let baseURL = try KagentServerAddress.normalizedBaseURL(from: "https://kagent.test/prefix/api/")

        // When
        let host = KagentConnectClientFactory.apiHost(for: baseURL)

        // Then
        XCTAssertEqual(host, "https://kagent.test/prefix/api")
    }

    // MARK: - Tests — origin

    func test_origin_lowercasesAndDropsDefaultPorts() throws {
        // When
        let https = KagentServerAddress.origin(of: try XCTUnwrap(URL(string: "https://Kagent.test:443/a")))
        let http = KagentServerAddress.origin(of: try XCTUnwrap(URL(string: "http://kagent.test:8080/a")))

        // Then
        XCTAssertEqual(https, "https://kagent.test")
        XCTAssertEqual(http, "http://kagent.test:8080")
    }

    // MARK: - Tests — issuer

    func test_issuerURL_withoutConfiguredIssuer_usesServerOrigin() throws {
        // Given
        let server = try KagentServerAddress.normalizedBaseURL(from: "https://kagent.test/path")

        // When
        let issuer = try KagentServerAddress.issuerURL(for: .empty, serverURL: server)

        // Then
        XCTAssertEqual(issuer.absoluteString, "https://kagent.test")
    }

    func test_issuerURL_withConfiguredIssuer_usesIt() throws {
        // Given
        let configuration = KagentServerConfiguration(
            serverURL: "https://kagent.test", issuerURL: " https://id.example.com/pocket ", clientID: ""
        )

        // When
        let issuer = try KagentServerAddress.issuerURL(
            for: configuration,
            serverURL: try XCTUnwrap(URL(string: "https://kagent.test"))
        )

        // Then
        XCTAssertEqual(issuer.absoluteString, "https://id.example.com/pocket")
    }

    func test_issuerURL_withInvalidIssuer_throwsInvalidServerURL() throws {
        // Given
        let configuration = KagentServerConfiguration(
            serverURL: "https://kagent.test", issuerURL: "id.example.com", clientID: ""
        )

        let serverURL = try XCTUnwrap(URL(string: "https://kagent.test"))

        // When / Then
        XCTAssertThrowsError(try KagentServerAddress.issuerURL(for: configuration, serverURL: serverURL)) { error in
            XCTAssertEqual(error as? KagentAuthError, .invalidServerURL)
        }
    }
}
