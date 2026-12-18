//
//  URLSchemeParserTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 18/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class URLSchemeParserTests: XCTestCase {
    // MARK: - Navigation

    func test_parse_newChat_returnsAction() throws {
        // Given
        let url = try XCTUnwrap(URL(string: "jackfield://new-chat"))

        // When
        let result = URLSchemeParser.parse(url)

        // Then
        XCTAssertEqual(result, .newChat)
    }

    func test_parse_search_returnsAction() throws {
        // Given
        let url = try XCTUnwrap(URL(string: "jackfield://search"))

        // When
        let result = URLSchemeParser.parse(url)

        // Then
        XCTAssertEqual(result, .search)
    }

    // MARK: - chat?text=

    func test_parse_chatText_returnsAction() throws {
        let url = try XCTUnwrap(URL(string: "jackfield://chat?text=Hello%20world"))
        let result = URLSchemeParser.parse(url)
        XCTAssertEqual(result, .chat(text: "Hello world", url: nil))
    }

    func test_parse_chatText_emptyText_returnsNil() throws {
        // Both query params missing → no action
        let url = try XCTUnwrap(URL(string: "jackfield://chat"))
        let result = URLSchemeParser.parse(url)
        XCTAssertNil(result)
    }

    // MARK: - chat?url=

    func test_parse_chatURL_returnsAction() throws {
        let url = try XCTUnwrap(URL(string: "jackfield://chat?url=https://example.com"))
        let result = URLSchemeParser.parse(url)
        XCTAssertEqual(result, .chat(text: nil, url: "https://example.com"))
    }

    func test_parse_chatTextAndURL_returnsAction() throws {
        let url = try XCTUnwrap(URL(string: "jackfield://chat?text=Look&url=https://example.com"))
        let result = URLSchemeParser.parse(url)
        XCTAssertEqual(result, .chat(text: "Look", url: "https://example.com"))
    }

    // MARK: - conversation?id=

    func test_parse_conversation_validUUID_returnsAction() throws {
        let id = UUID()
        let url = try XCTUnwrap(URL(string: "jackfield://conversation?id=\(id.uuidString)"))
        let result = URLSchemeParser.parse(url)
        XCTAssertEqual(result, .conversation(id: id))
    }

    func test_parse_conversation_invalidUUID_returnsNil() throws {
        let url = try XCTUnwrap(URL(string: "jackfield://conversation?id=not-a-uuid"))
        let result = URLSchemeParser.parse(url)
        XCTAssertNil(result)
    }

    func test_parse_conversation_missingID_returnsNil() throws {
        let url = try XCTUnwrap(URL(string: "jackfield://conversation"))
        let result = URLSchemeParser.parse(url)
        XCTAssertNil(result)
    }

    // MARK: - Unknown / Invalid

    func test_parse_oauthCallback_returnsAction() throws {
        let url = try XCTUnwrap(URL(string: "jackfield://oauth-callback?code=abc123&state=xyz"))
        let result = URLSchemeParser.parse(url)
        XCTAssertEqual(result, .oauthCallback(url: url.absoluteString))
    }

    func test_parse_reverseDomainOAuthCallback_returnsAction() throws {
        let url = try XCTUnwrap(URL(string: "wtf.stump.jackfield:/oauth-callback?code=abc123&state=xyz"))
        let result = URLSchemeParser.parse(url)
        XCTAssertEqual(result, .oauthCallback(url: url.absoluteString))
    }

    func test_parse_reverseDomainUnknownPath_returnsNil() throws {
        let url = try XCTUnwrap(URL(string: "wtf.stump.jackfield:/new-chat"))
        XCTAssertNil(URLSchemeParser.parse(url))
    }

    func test_oauthRedirectURL_usesReverseDomainScheme() {
        // Cairn rejects single-label custom schemes, so registration must use the RFC 8252 reverse-domain form.
        let redirectURL = MCPOAuthManager.oauthRedirectURL()
        XCTAssertEqual(redirectURL.absoluteString, "wtf.stump.jackfield:/oauth-callback")
        XCTAssertEqual(URLSchemeParser.parse(redirectURL), .oauthCallback(url: redirectURL.absoluteString))
    }

    func test_parse_kagentOAuthCallback_returnsAction() throws {
        let url = try XCTUnwrap(URL(string: "jackfield://kagent-oauth-callback?code=abc123&state=xyz"))
        let result = URLSchemeParser.parse(url)
        XCTAssertEqual(result, .kagentOAuthCallback(url: url.absoluteString))
    }

    func test_parse_unknownHost_returnsNil() throws {
        let url = try XCTUnwrap(URL(string: "jackfield://unknown"))
        let result = URLSchemeParser.parse(url)
        XCTAssertNil(result)
    }

    func test_parse_shareHost_returnsNil() throws {
        // "share" is handled separately by ShareManager, not URLSchemeParser
        let url = try XCTUnwrap(URL(string: "jackfield://share"))
        let result = URLSchemeParser.parse(url)
        XCTAssertNil(result)
    }

    func test_parse_wrongScheme_returnsNil() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let result = URLSchemeParser.parse(url)
        XCTAssertNil(result)
    }

    func test_parse_originalAppScheme_returnsNil() throws {
        // OpenClient can be installed next to Jackfield and keeps its own scheme.
        let url = try XCTUnwrap(URL(string: "openclient://new-chat"))
        let result = URLSchemeParser.parse(url)
        XCTAssertNil(result)
    }

    func test_parse_schemeCaseInsensitive() throws {
        let url = try XCTUnwrap(URL(string: "Jackfield://chat?text=Hi"))
        let result = URLSchemeParser.parse(url)
        XCTAssertEqual(result, .chat(text: "Hi", url: nil))
    }
}
