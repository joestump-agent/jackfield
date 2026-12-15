//
//  URLSchemeManagerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class URLSchemeManagerTests: XCTestCase {
    // MARK: - Tests

    func test_receive_kagentCallback_handsItOverAtOnceWithoutPendingAction() throws {
        // Given
        let callback = try XCTUnwrap(URL(string: "jackfield://kagent-oauth-callback?code=abc&state=xyz"))
        let received = CallbackRecorder()
        let sut = URLSchemeManager(kagentCallbackHandler: { received.urls.append($0) })

        // When
        sut.receive(callback)

        // Then: no view needs to be on screen for the sign-in to complete.
        XCTAssertEqual(received.urls, [callback])
        XCTAssertNil(sut.pendingAction)
    }

    func test_receive_kagentCallback_keepsAnUnrelatedPendingAction() throws {
        // Given
        let callback = try XCTUnwrap(URL(string: "jackfield://kagent-oauth-callback?code=abc&state=xyz"))
        let received = CallbackRecorder()
        let sut = URLSchemeManager(kagentCallbackHandler: { received.urls.append($0) })
        sut.pendingAction = .newChat

        // When
        sut.receive(callback)

        // Then
        XCTAssertEqual(received.urls, [callback])
        XCTAssertEqual(sut.pendingAction, .newChat)
    }

    func test_receive_otherActions_waitsForHomeViewModel() throws {
        // Given
        let url = try XCTUnwrap(URL(string: "jackfield://chat?text=hello"))
        let received = CallbackRecorder()
        let sut = URLSchemeManager(kagentCallbackHandler: { received.urls.append($0) })

        // When
        sut.receive(url)

        // Then
        XCTAssertEqual(received.urls, [])
        XCTAssertEqual(sut.pendingAction, URLSchemeParser.parse(url))
    }

    func test_receive_mcpCallback_isNotGivenToTheKagentManager() throws {
        // Given
        let callback = try XCTUnwrap(URL(string: "jackfield://oauth-callback?code=abc&state=xyz"))
        let received = CallbackRecorder()
        let sut = URLSchemeManager(kagentCallbackHandler: { received.urls.append($0) })

        // When
        sut.receive(callback)

        // Then
        XCTAssertEqual(received.urls, [])
        XCTAssertEqual(sut.pendingAction, .oauthCallback(url: callback.absoluteString))
    }

    func test_receive_unrecognisedURL_isIgnored() throws {
        // Given
        let url = try XCTUnwrap(URL(string: "jackfield://unknown"))
        let received = CallbackRecorder()
        let sut = URLSchemeManager(kagentCallbackHandler: { received.urls.append($0) })

        // When
        sut.receive(url)

        // Then
        XCTAssertEqual(received.urls, [])
        XCTAssertNil(sut.pendingAction)
    }

    // MARK: - Support

    private final class CallbackRecorder {
        var urls: [URL] = []
    }
}
