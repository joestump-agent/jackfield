//
//  MCPToolNameTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The names an MCP tool is made with, which the chat reads for every tool whenever it draws.
final class MCPToolNameTests: XCTestCase {
    /// `prefixedName` is the function name the model calls and the key saved approvals and transcripts refer to, so
    /// these values were taken from the implementation that computed it on every read and must never change.
    func test_prefixedName_isByteIdenticalToTheNameModelsAlreadyKnow() {
        let cases = [
            ("github", "create_issue", "mcp_e8acfc7ccabdab5a78fb5a6386de6d82805470e3052da54f31435ca914a0"),
            ("", "search", "mcp_f9dc02806a5e7777f5c9f7186bef12af42f5befc47d0c23563642e63af1c"),
            ("srv-1", "búsqueda/日本 🔧", "mcp_77761f7fd8a5209545eeb544869a3e61beb862a65340a7783af69c125260")
        ]

        for (serverId, name, expected) in cases {
            let tool = MCPToolInfo(
                name: name, description: nil, serverId: serverId, serverName: "Server", inputSchema: nil
            )

            XCTAssertEqual(tool.prefixedName, expected)
        }
    }

    func test_decodedTool_takesTheNamesOfTheServerItIsGivenTo() throws {
        // Given
        let data = Data(#"{"name":"create_issue","title":"Create\u202e issue","description":"Opens an issue"}"#.utf8)
        let server = MCPServerInfo(serverId: "github", serverName: "GitHub", description: nil, allowedTools: nil)

        // When
        let decoded = try JSONDecoder().decode(MCPToolInfo.self, from: data)
        let tool = decoded.withServer(server)

        // Then
        XCTAssertEqual(decoded.id, MCPToolInfo.identifier(serverId: "", name: "create_issue"))
        XCTAssertEqual(tool.id, MCPToolInfo.identifier(serverId: "github", name: "create_issue"))
        XCTAssertEqual(tool.prefixedName, "mcp_e8acfc7ccabdab5a78fb5a6386de6d82805470e3052da54f31435ca914a0")
        XCTAssertEqual(tool.displayName, "create_issue")
        XCTAssertEqual(tool.displayTitle, "Create issue")
        XCTAssertEqual(tool.displayDescription, "Opens an issue")
        XCTAssertEqual(tool.chatDisplayName, "Create issue")
    }
}
