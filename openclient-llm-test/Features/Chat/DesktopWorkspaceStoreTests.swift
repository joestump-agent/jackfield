//
//  DesktopWorkspaceStoreTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

final class DesktopWorkspaceStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var sut: DesktopWorkspaceStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "DesktopWorkspaceStoreTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        sut = DesktopWorkspaceStore(defaults: try XCTUnwrap(defaults))
    }

    override func tearDownWithError() throws {
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        try super.tearDownWithError()
    }

    func test_workspacePath_withoutBinding_isNil() {
        // When / Then
        XCTAssertNil(sut.workspacePath(for: UUID()))
    }

    func test_setWorkspacePath_remembersEachChatsFolderSeparately() throws {
        // Given
        let first = UUID()
        let second = UUID()

        // When
        sut.setWorkspacePath("/Users/example/first", for: first)
        sut.setWorkspacePath("/Users/example/second", for: second)

        // Then
        XCTAssertEqual(sut.workspacePath(for: first), "/Users/example/first")
        XCTAssertEqual(sut.workspacePath(for: second), "/Users/example/second")
    }

    func test_setWorkspacePath_trimsAndTreatsBlankAsRemoved() throws {
        // Given
        let conversationID = UUID()
        sut.setWorkspacePath("/Users/example/first", for: conversationID)

        // When
        sut.setWorkspacePath("  ", for: conversationID)

        // Then
        XCTAssertNil(sut.workspacePath(for: conversationID))
    }

    func test_setWorkspacePath_nil_forgetsTheFolder() throws {
        // Given
        let conversationID = UUID()
        sut.setWorkspacePath("/Users/example/first", for: conversationID)

        // When
        sut.setWorkspacePath(nil, for: conversationID)

        // Then
        XCTAssertNil(sut.workspacePath(for: conversationID))
        XCTAssertNil(defaults.dictionary(forKey: DesktopWorkspaceStore.defaultsKey))
    }

    func test_removeAll_forgetsEveryFolder() throws {
        // Given
        sut.setWorkspacePath("/Users/example/first", for: UUID())

        // When
        sut.removeAll()

        // Then
        XCTAssertNil(defaults.dictionary(forKey: DesktopWorkspaceStore.defaultsKey))
    }
}
