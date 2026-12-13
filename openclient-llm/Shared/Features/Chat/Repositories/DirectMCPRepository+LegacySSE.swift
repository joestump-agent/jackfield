//
//  DirectMCPRepository+LegacySSE
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension DirectMCPRepository {
    // MARK: - Legacy HTTP + SSE

    struct LegacySSEChannel {
        let endpointURL: URL
        let payloads: AsyncThrowingStream<Data, Error>
        let dataTask: URLSessionTask

        /// The server keeps the event stream open, so every channel must be closed after its last response.
        func close() { dataTask.cancel() }

        func waitForPayload(id: Int) async throws -> Data? {
            for try await payload in payloads
                where DirectMCPRepository.matchesEnvelopeID(payload, id: id) {
                return payload
            }
            return nil
        }
    }

    func openAuthorizedLegacySSEChannel(
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials
    ) async throws -> (channel: LegacySSEChannel, credentials: DirectMCPCredentials) {
        do {
            let channel = try await openLegacySSEChannel(configuration: configuration, credentials: credentials)
            return (channel, credentials)
        } catch APIError.httpError(statusCode: 401) {
            let recovered = try await recoverOAuthCredentials(configuration: configuration, current: credentials)
            let channel = try await openLegacySSEChannel(configuration: configuration, credentials: recovered)
            return (channel, recovered)
        }
    }

    func openLegacySSEChannel(
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials
    ) async throws -> LegacySSEChannel {
        let baseURL = try validatedURL(configuration.url)
        var request = URLRequest(url: baseURL)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutInterval
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        apply(credentials: credentials, to: &request)

        let (bytes, response) = try await session.bytes(
            for: request, delegate: ServerRequestRedirectDelegate.shared
        )
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: http.statusCode)
        }
        let dataTask = bytes.task
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Data.self)
        continuation.onTermination = { _ in dataTask.cancel() }
        Task.detached {
            var parser = ServerSentEventParser()
            do {
                for try await byte in bytes {
                    if let payload = try parser.append(byte) {
                        continuation.yield(Data(payload.utf8))
                    }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        do {
            let endpointURL = try await legacyEndpointURL(from: stream, baseURL: baseURL)
            return LegacySSEChannel(endpointURL: endpointURL, payloads: stream, dataTask: dataTask)
        } catch {
            dataTask.cancel()
            throw error
        }
    }

    func legacyEndpointURL(
        from stream: AsyncThrowingStream<Data, Error>,
        baseURL: URL
    ) async throws -> URL {
        var iterator = stream.makeAsyncIterator()
        guard let firstPayload = try await iterator.next() else {
            throw DirectMCPError.streamEndedWithoutResponse
        }
        let endpointText = String(data: firstPayload, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !endpointText.isEmpty,
              let endpointURL = URL(string: endpointText, relativeTo: baseURL)?.absoluteURL else {
            throw APIError.invalidResponse
        }
        // Requests to this endpoint carry the server credentials; never send them to another origin.
        guard ServerRequestRedirectDelegate.hasSameOrigin(baseURL, endpointURL) else {
            throw DirectMCPError.untrustedEndpoint
        }
        return endpointURL
    }

    func postLegacy(
        endpointURL: URL,
        credentials: DirectMCPCredentials,
        body: Data
    ) async throws -> Int {
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        apply(credentials: credentials, to: &request)
        request.httpBody = body

        let (_, response) = try await session.data(for: request, delegate: ServerRequestRedirectDelegate.shared)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        return http.statusCode
    }

    func initializeLegacySSE(
        channel: LegacySSEChannel,
        configuration: MCPServerConfiguration,
        credentials: DirectMCPCredentials
    ) async throws -> DirectMCPCredentials {
        var currentCredentials = credentials
        let initializeBody = try JSONEncoder().encode(MCPJSONRPCRequest(
            id: 1,
            method: "initialize",
            params: .object(initializeParams())
        ))
        var status = try await postLegacy(
            endpointURL: channel.endpointURL, credentials: credentials, body: initializeBody
        )
        if status == 401 {
            currentCredentials = try await recoverOAuthCredentials(
                configuration: configuration,
                current: credentials
            )
            status = try await postLegacy(
                endpointURL: channel.endpointURL, credentials: currentCredentials, body: initializeBody
            )
        }
        guard (200...299).contains(status) else { throw APIError.httpError(statusCode: status) }
        guard let initializeData = try await channel.waitForPayload(id: 1) else {
            throw DirectMCPError.streamEndedWithoutResponse
        }
        let envelope = try decodeEnvelope(MCPInitializeResult.self, from: initializeData)
        if let error = envelope.error {
            throw APIError.invalidRequest(
                String(localized: "The MCP server failed to initialize: \(error.message)")
            )
        }
        guard envelope.result != nil else { throw APIError.invalidResponse }
        let notificationBody = try JSONEncoder().encode(
            MCPJSONRPCRequest(id: nil, method: "notifications/initialized", params: nil)
        )
        _ = try? await postLegacy(
            endpointURL: channel.endpointURL, credentials: currentCredentials, body: notificationBody
        )
        return currentCredentials
    }

    func listToolsLegacySSE(
        configuration: MCPServerConfiguration,
        credentials initialCredentials: DirectMCPCredentials
    ) async throws -> [MCPToolInfo] {
        let opened = try await openAuthorizedLegacySSEChannel(
            configuration: configuration, credentials: initialCredentials
        )
        let channel = opened.channel
        defer { channel.close() }
        let credentials = try await initializeLegacySSE(
            channel: channel, configuration: configuration, credentials: opened.credentials
        )
        var tools: [MCPToolInfo] = []
        var cursor: String?
        var requestID = 1
        var hasMore = true
        while hasMore {
            requestID += 1
            var params: [String: MCPCallValue] = [:]
            if let cursor { params["cursor"] = .string(cursor) }
            let body = try JSONEncoder().encode(MCPJSONRPCRequest(
                id: requestID,
                method: "tools/list",
                params: .object(params)
            ))
            let status = try await postLegacy(
                endpointURL: channel.endpointURL, credentials: credentials, body: body
            )
            guard (200...299).contains(status) else { throw APIError.httpError(statusCode: status) }
            guard let payload = try await channel.waitForPayload(id: requestID) else {
                throw DirectMCPError.streamEndedWithoutResponse
            }
            let envelope = try decodeEnvelope(MCPToolsListResult.self, from: payload)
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

    func callToolLegacySSE(
        configuration: MCPServerConfiguration,
        credentials initialCredentials: DirectMCPCredentials,
        toolName: String,
        arguments: String
    ) async throws -> String {
        let opened = try await openAuthorizedLegacySSEChannel(
            configuration: configuration, credentials: initialCredentials
        )
        let channel = opened.channel
        defer { channel.close() }
        let credentials = try await initializeLegacySSE(
            channel: channel, configuration: configuration, credentials: opened.credentials
        )
        let parsedArguments = try parseArguments(arguments)
        let body = try JSONEncoder().encode(MCPJSONRPCRequest(
            id: 2,
            method: "tools/call",
            params: .object([
                "name": .string(toolName),
                "arguments": .object(parsedArguments)
            ])
        ))
        let status = try await postLegacy(
            endpointURL: channel.endpointURL, credentials: credentials, body: body
        )
        guard (200...299).contains(status) else { throw APIError.httpError(statusCode: status) }
        guard let payload = try await channel.waitForPayload(id: 2) else {
            throw DirectMCPError.streamEndedWithoutResponse
        }
        let envelope = try decodeEnvelope(MCPDirectCallResult.self, from: payload)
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
