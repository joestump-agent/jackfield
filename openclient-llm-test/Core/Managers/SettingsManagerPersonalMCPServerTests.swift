//
//  SettingsManagerPersonalMCPServerTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SettingsManagerPersonalMCPServerTests: XCTestCase {
    // MARK: - Properties

    private var sut: SettingsManager!
    private var defaults: UserDefaults!
    private var keychain: MockKeychainManager!
    private let suiteName = "com.artcc.openclient-llm.test.personal-mcp"

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        keychain = MockKeychainManager()
        sut = SettingsManager(defaults: defaults, keychainManager: keychain)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        sut = nil
        defaults = nil
        keychain = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_getPersonalMCPServers_withoutStoredValue_returnsEmpty() {
        // When
        let servers = sut.getPersonalMCPServers()

        // Then
        XCTAssertEqual(servers, [])
    }

    func test_setPersonalMCPServers_roundTripsSortedById() {
        // Given
        let firstID = UUID()
        let secondID = UUID()
        let first = personalServer(id: firstID, name: "First")
        let second = personalServer(id: secondID, name: "Second")

        // When
        sut.setPersonalMCPServers([second, first])

        // Then
        let expectedOrder = [firstID, secondID].sorted { $0.uuidString < $1.uuidString }
        let stored = sut.getPersonalMCPServers()
        XCTAssertEqual(stored.map(\.id), expectedOrder)
        let namesByID = Dictionary(uniqueKeysWithValues: [(firstID, first.displayName), (secondID, second.displayName)])
        XCTAssertEqual(stored.map(\.displayName), expectedOrder.map { namesByID[$0] })
    }

    func test_setPersonalMCPServers_postsChangeNotifications() {
        // Given
        let counter = ChangeCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: .personalMCPConfigurationsDidChange, object: nil, queue: nil
        ) { _ in
            counter.increment()
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let server = personalServer(name: "Notified")

        // When
        sut.setPersonalMCPServers([server])
        sut.setPersonalMCPServers([server])

        // Then
        XCTAssertEqual(counter.count, 1)
    }

    func test_getSetPersonalMCPServerOAuthMetadata_roundTrips() {
        // Given
        let serverID = UUID().uuidString
        let metadata = MCPServerOAuthMetadata(
            authorizationEndpoint: "https://auth.example.com/authorize",
            tokenEndpoint: "https://auth.example.com/token",
            issuer: "https://auth.example.com",
            accessTokenExpirationDate: Date(timeIntervalSince1970: 2_000)
        )

        // When
        sut.setPersonalMCPServerOAuthMetadata(metadata, serverId: serverID)

        // Then
        XCTAssertEqual(sut.getPersonalMCPServerOAuthMetadata(serverId: serverID), metadata)
    }

    func test_setPersonalMCPServerOAuthMetadata_nilRemovesStoredMetadata() {
        // Given
        let serverID = UUID().uuidString
        sut.setPersonalMCPServerOAuthMetadata(
            MCPServerOAuthMetadata(
                authorizationEndpoint: "https://auth.example.com/authorize",
                tokenEndpoint: "https://auth.example.com/token",
                issuer: nil,
                accessTokenExpirationDate: nil
            ),
            serverId: serverID
        )

        // When
        sut.setPersonalMCPServerOAuthMetadata(nil, serverId: serverID)

        // Then
        XCTAssertNil(sut.getPersonalMCPServerOAuthMetadata(serverId: serverID))
    }

    func test_deleteAll_clearsPersonalMCPServersAndOAuthMetadata() {
        // Given
        let server = personalServer(name: "Swept")
        sut.setPersonalMCPServers([server])
        sut.setPersonalMCPServerOAuthMetadata(
            MCPServerOAuthMetadata(
                authorizationEndpoint: "https://auth.example.com/authorize",
                tokenEndpoint: "https://auth.example.com/token",
                issuer: nil,
                accessTokenExpirationDate: nil
            ),
            serverId: server.id.uuidString
        )

        // When
        sut.deleteAll()

        // Then
        XCTAssertTrue(sut.getPersonalMCPServers().isEmpty)
        XCTAssertNil(sut.getPersonalMCPServerOAuthMetadata(serverId: server.id.uuidString))
        XCTAssertNil(defaults.data(forKey: "personalMCPServers"))
        XCTAssertTrue(
            defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("personalMCPServerOAuth.") }
        )
    }

    // MARK: - Helpers

    private func personalServer(id: UUID = UUID(), name: String) -> MCPServerConfiguration {
        MCPServerConfiguration(
            id: id,
            displayName: name,
            url: "https://mcp.example.com",
            transport: .auto,
            authType: .none,
            updatedAt: Date(timeIntervalSince1970: 1_000)
        )
    }
}

// Safety: The notification block runs synchronously on the posting thread within this test.
private final class ChangeCounter: @unchecked Sendable {
    private var value = 0

    func increment() {
        value += 1
    }

    var count: Int { value }
}
