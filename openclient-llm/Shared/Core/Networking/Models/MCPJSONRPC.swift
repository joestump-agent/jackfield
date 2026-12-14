//
//  MCPJSONRPC.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - MCPJSONRPCError

nonisolated struct MCPJSONRPCError: Decodable, Sendable {
    let code: Int
    let message: String
    let data: MCPCallValue?
}

// MARK: - MCPJSONRPCEnvelope

nonisolated struct MCPJSONRPCEnvelope<Result: Decodable & Sendable>: Decodable, Sendable {
    let id: Int?
    let result: Result?
    let error: MCPJSONRPCError?
}

// MARK: - MCPJSONRPCRequest

nonisolated struct MCPJSONRPCRequest: Encodable, Sendable {
    let id: Int?
    let method: String
    let params: MCPCallValue?

    private enum CodingKeys: String, CodingKey {
        case jsonrpc
        case id
        case method
        case params
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("2.0", forKey: .jsonrpc)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encode(method, forKey: .method)
        try container.encodeIfPresent(params, forKey: .params)
    }
}

// MARK: - MCPInitializeResult

nonisolated struct MCPInitializeResult: Decodable, Sendable {
    let protocolVersion: String?
    let capabilities: MCPCallValue?
    let serverInfo: MCPServerDescriptor?
    let instructions: String?
}

nonisolated struct MCPServerDescriptor: Decodable, Sendable {
    let name: String?
    let title: String?
    let version: String?
}

// MARK: - MCP tools

nonisolated struct MCPToolsListResult: Decodable, Sendable {
    let tools: [MCPDirectToolInfo]?
    let nextCursor: String?
}

nonisolated struct MCPDirectToolInfo: Decodable, Sendable {
    let name: String
    let title: String?
    let description: String?
    let inputSchema: MCPCallValue?
    let outputSchema: MCPCallValue?
}

// MARK: - MCP tool calls

nonisolated struct MCPDirectCallResult: Decodable, Sendable {
    let content: [MCPDirectContentItem]?
    let isError: Bool?
    let structuredContent: MCPCallValue?
}

nonisolated struct MCPDirectContentItem: Decodable, Sendable {
    let type: String
    let text: String?
    let data: String?
    let mimeType: String?
    let uri: String?
    let resource: MCPDirectResource?
}

nonisolated struct MCPDirectResource: Decodable, Sendable {
    let uri: String?
    let text: String?
    let mimeType: String?
    let blob: String?
}
