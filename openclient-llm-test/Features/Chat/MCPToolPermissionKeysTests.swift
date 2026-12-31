//
//  MCPToolPermissionKeysTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class MCPToolPermissionKeysTests: XCTestCase {
    /// Saved permissions are filed under these keys. If one of these values changes, everyone's
    /// saved tool permissions are lost. They were computed outside the app, from the key's format.
    func test_key_knownTools_matchesThePersistedFormat() throws {
        // Given
        let personalID = "00000000-0000-0000-0000-0000000000AA"
        let settings = MockSettingsManager()
        settings.serverBaseURL = "HTTPS://Example.com:443/v1/"
        settings.mcpAuthorizationScope = "scope"
        settings.personalMCPServers = [MCPServerConfiguration(
            id: try XCTUnwrap(UUID(uuidString: personalID)),
            displayName: "Tools",
            url: "https://tools.example.com/mcp",
            transport: .auto,
            authType: .none,
            updatedAt: Date(timeIntervalSince1970: 1_000)
        )]

        // When
        let sut = MCPToolPermissionKeys(settingsManager: settings)

        // Then
        XCTAssertEqual(
            sut.key(for: makeTool(serverId: "github")),
            "6a4b397dc5f6625b51cab474748dbdca75f00d74f5d5fe0abc7f5a822dfaa91d"
        )
        XCTAssertEqual(
            sut.key(for: makeTool(serverId: personalID)),
            "02c4518f621f60a17eb6612206cc87b7a13c84f3e5572e36854405502f711168"
        )
    }

    private func makeTool(serverId: String) -> MCPToolInfo {
        MCPToolInfo(
            name: "create_issue",
            description: "Create an issue",
            serverId: serverId,
            serverName: "Server",
            inputSchema: nil,
            rawInputSchemaData: Data(#"{"type":"object"}"#.utf8)
        )
    }
}
