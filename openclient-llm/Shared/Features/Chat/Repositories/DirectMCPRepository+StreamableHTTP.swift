//
//  DirectMCPRepository+StreamableHTTP
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension DirectMCPRepository {
    // MARK: - Streamable HTTP

    struct StreamablePostResult {
        let response: HTTPURLResponse
        let payload: Data
    }

    struct StreamableExchange {
        let result: StreamablePostResult
        let session: DirectMCPSession
        let credentials: DirectMCPCredentials
    }

    func postStreamable(
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials,
        mcpSession: DirectMCPSession?,
        body: Data,
        waitingForID: Int?
    ) async throws -> StreamablePostResult {
        var request = URLRequest(url: try validatedURL(configuration.url))
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        apply(credentials: credentials, to: &request)
        applySessionHeaders(mcpSession, to: &request)
        request.httpBody = body

        let (bytes, response) = try await session.bytes(
            for: request, delegate: ServerRequestRedirectDelegate.shared
        )
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        if !(200...299).contains(http.statusCode) {
            let payload = try await collectPayload(bytes, limit: 256 * 1_024)
            return StreamablePostResult(response: http, payload: payload)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/event-stream") {
            let payloadData = try await readMatchingSSEEvent(bytes: bytes, waitingForID: waitingForID)
            return StreamablePostResult(response: http, payload: payloadData)
        }

        let payload = try await collectPayload(bytes)
        return StreamablePostResult(response: http, payload: payload)
    }

    func applySessionHeaders(_ mcpSession: DirectMCPSession?, to request: inout URLRequest) {
        if let sessionID = mcpSession?.sessionID {
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        if let protocolVersion = mcpSession?.protocolVersion {
            request.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        }
    }

    func collectPayload(
        _ bytes: URLSession.AsyncBytes,
        limit: Int? = nil
    ) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            if let limit, data.count >= limit { break }
            guard !Task.isCancelled else { break }
            data.append(byte)
        }
        return data
    }

    func readMatchingSSEEvent(
        bytes: URLSession.AsyncBytes,
        waitingForID: Int?
    ) async throws -> Data {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeoutInterval))
        var parser = ServerSentEventParser()
        for try await byte in bytes {
            if ContinuousClock.now > deadline {
                throw APIError.networkError(
                    String(localized: "The request timed out. The server may be slow or unreachable.")
                )
            }
            guard let payload = try parser.append(byte) else { continue }
            if let waitingForID {
                if Self.matchesEnvelopeID(Data(payload.utf8), id: waitingForID) {
                    return Data(payload.utf8)
                }
            } else {
                return Data(payload.utf8)
            }
        }
        throw DirectMCPError.streamEndedWithoutResponse
    }

    func performInitialize(
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials
    ) async throws -> (session: DirectMCPSession, credentials: DirectMCPCredentials) {
        var currentCredentials = credentials
        let initializeBody = try JSONEncoder().encode(MCPJSONRPCRequest(
            id: 1,
            method: "initialize",
            params: .object(initializeParams())
        ))
        var result = try await postStreamable(
            configuration: configuration,
            credentials: currentCredentials,
            mcpSession: nil,
            body: initializeBody,
            waitingForID: 1
        )
        if result.response.statusCode == 401 {
            currentCredentials = try await recoverOAuthCredentials(
                configuration: configuration,
                current: credentials
            )
            result = try await postStreamable(
                configuration: configuration,
                credentials: currentCredentials,
                mcpSession: nil,
                body: initializeBody,
                waitingForID: 1
            )
        }
        guard (200...299).contains(result.response.statusCode) else {
            throw APIError.httpError(statusCode: result.response.statusCode)
        }
        let envelope = try decodeEnvelope(MCPInitializeResult.self, from: result.payload)
        if let error = envelope.error {
            throw APIError.invalidRequest(
                String(localized: "The MCP server failed to initialize: \(error.message)")
            )
        }
        let session = makeSession(from: envelope.result, response: result.response)
        let notificationBody = try JSONEncoder().encode(
            MCPJSONRPCRequest(id: nil, method: "notifications/initialized", params: nil)
        )
        _ = try? await postStreamable(
            configuration: configuration,
            credentials: currentCredentials,
            mcpSession: session,
            body: notificationBody,
            waitingForID: nil
        )
        return (session, currentCredentials)
    }

    func makeSession(
        from initializeResult: MCPInitializeResult?,
        response: HTTPURLResponse
    ) -> DirectMCPSession {
        let protocolVersion = initializeResult?.protocolVersion ?? Self.preferredProtocolVersion
        return DirectMCPSession(
            sessionID: response.value(forHTTPHeaderField: "Mcp-Session-Id"),
            protocolVersion: protocolVersion
        )
    }

    func exchangeStreamable(
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials,
        mcpSession: DirectMCPSession,
        body: Data,
        waitingForID: Int
    ) async throws -> StreamableExchange {
        var currentSession = mcpSession
        var currentCredentials = credentials
        var result = try await postStreamable(
            configuration: configuration,
            credentials: currentCredentials,
            mcpSession: currentSession,
            body: body,
            waitingForID: waitingForID
        )
        if result.response.statusCode == 401 {
            currentCredentials = try await recoverOAuthCredentials(
                configuration: configuration, current: currentCredentials
            )
            result = try await postStreamable(
                configuration: configuration,
                credentials: currentCredentials,
                mcpSession: currentSession,
                body: body,
                waitingForID: waitingForID
            )
        }
        if result.response.statusCode == 404 {
            await sessionStore.reset(serverId: configuration.id.uuidString)
            let initialized = try await performInitialize(
                configuration: configuration,
                credentials: currentCredentials
            )
            currentSession = initialized.session
            currentCredentials = initialized.credentials
            await sessionStore.setSession(currentSession, serverId: configuration.id.uuidString)
            result = try await postStreamable(
                configuration: configuration,
                credentials: currentCredentials,
                mcpSession: currentSession,
                body: body,
                waitingForID: waitingForID
            )
        }
        return StreamableExchange(
            result: result, session: currentSession, credentials: currentCredentials
        )
    }

    func mapTools(
        _ directTools: [MCPDirectToolInfo],
        server configuration: MCPServerConfiguration
    ) throws -> [MCPToolInfo] {
        try directTools.map { directTool in
            let schemaData: Data?
            if let inputSchema = directTool.inputSchema {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                schemaData = try? encoder.encode(inputSchema)
            } else {
                schemaData = nil
            }
            let inputSchema: MCPJSONSchema?
            if let schemaData {
                inputSchema = try? JSONDecoder().decode(MCPJSONSchema.self, from: schemaData)
            } else {
                inputSchema = nil
            }
            return MCPToolInfo(
                name: directTool.name,
                description: directTool.description ?? directTool.title,
                title: directTool.title,
                serverId: configuration.id.uuidString,
                serverName: configuration.displayName,
                inputSchema: inputSchema,
                rawInputSchemaData: schemaData
            )
        }
    }

    func listToolsStreamable(
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials
    ) async throws -> [MCPToolInfo] {
        var mcpSession = await sessionStore.session(serverId: configuration.id.uuidString)
        var currentCredentials = credentials
        if mcpSession == nil {
            let initialized = try await performInitialize(
                configuration: configuration,
                credentials: credentials
            )
            mcpSession = initialized.session
            currentCredentials = initialized.credentials
            await sessionStore.setSession(mcpSession, serverId: configuration.id.uuidString)
        }
        guard var session = mcpSession else { throw DirectMCPError.streamEndedWithoutResponse }

        var tools: [MCPToolInfo] = []
        var cursor: String?
        var hasMore = true
        while hasMore {
            let requestID = await sessionStore.nextRequestID()
            var params: [String: MCPCallValue] = [:]
            if let cursor { params["cursor"] = .string(cursor) }
            let body = try JSONEncoder().encode(MCPJSONRPCRequest(
                id: requestID,
                method: "tools/list",
                params: .object(params)
            ))
            let exchange = try await exchangeStreamable(
                configuration: configuration,
                credentials: currentCredentials,
                mcpSession: session,
                body: body,
                waitingForID: requestID
            )
            currentCredentials = exchange.credentials
            session = exchange.session
            await sessionStore.setSession(exchange.session, serverId: configuration.id.uuidString)
            guard (200...299).contains(exchange.result.response.statusCode) else {
                throw APIError.httpError(statusCode: exchange.result.response.statusCode)
            }
            let envelope = try decodeEnvelope(MCPToolsListResult.self, from: exchange.result.payload)
            if let error = envelope.error {
                throw APIError.invalidRequest(
                    String(localized: "The MCP server failed to list tools: \(error.message)")
                )
            }
            guard let listResult = envelope.result else { throw APIError.invalidResponse }
            tools += try mapTools(listResult.tools ?? [], server: configuration)
            cursor = listResult.nextCursor
            hasMore = cursor.map { !$0.isEmpty } ?? false
        }
        return tools
    }

    func callToolStreamable(
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials,
        toolName: String,
        arguments: String
    ) async throws -> String {
        var mcpSession = await sessionStore.session(serverId: configuration.id.uuidString)
        var currentCredentials = credentials
        if mcpSession == nil {
            let initialized = try await performInitialize(
                configuration: configuration,
                credentials: credentials
            )
            mcpSession = initialized.session
            currentCredentials = initialized.credentials
            await sessionStore.setSession(initialized.session, serverId: configuration.id.uuidString)
        }
        guard let session = mcpSession else { throw DirectMCPError.streamEndedWithoutResponse }

        let parsedArguments = try parseArguments(arguments)
        let requestID = await sessionStore.nextRequestID()
        let body = try JSONEncoder().encode(MCPJSONRPCRequest(
            id: requestID,
            method: "tools/call",
            params: .object([
                "name": .string(toolName),
                "arguments": .object(parsedArguments)
            ])
        ))
        let exchange = try await exchangeStreamable(
            configuration: configuration,
            credentials: currentCredentials,
            mcpSession: session,
            body: body,
            waitingForID: requestID
        )
        currentCredentials = exchange.credentials
        await sessionStore.setSession(exchange.session, serverId: configuration.id.uuidString)
        guard (200...299).contains(exchange.result.response.statusCode) else {
            throw APIError.httpError(statusCode: exchange.result.response.statusCode)
        }
        let envelope = try decodeEnvelope(MCPDirectCallResult.self, from: exchange.result.payload)
        if let error = envelope.error {
            throw APIError.toolExecutionFailed(
                String(localized: "The MCP server reported a tool error: \(error.message)")
            )
        }
        guard let callResult = envelope.result else { throw APIError.invalidResponse }
        let content = callResult.content ?? []
        guard !content.isEmpty else { throw APIError.invalidResponse }
        if callResult.isError == true {
            throw APIError.toolExecutionFailed(String(localized: "The MCP server reported a tool error."))
        }
        let text = String(content.compactMap(\.text).joined(separator: "\n").prefix(100_000))
        return text
    }
}
