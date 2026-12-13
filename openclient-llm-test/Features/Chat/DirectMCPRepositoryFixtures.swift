//
//  DirectMCPRepositoryFixtures.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// MARK: - LiteLLM Fixture Repository

@MainActor
struct FixtureLiteLLMRepository: MCPRepositoryProtocol {
    let servers: [MCPServerInfo]
    let tools: [MCPToolInfo]

    func fetchServers() async throws -> [MCPServerInfo] { servers }

    func fetchTools(serverId: String) async throws -> [MCPToolInfo] {
        tools.map { tool in
            MCPToolInfo(
                name: tool.name,
                description: tool.description,
                serverId: serverId,
                serverName: serverId,
                inputSchema: tool.inputSchema
            )
        }
    }

    func executeTool(serverId: String, toolName: String, arguments: String) async throws -> String {
        "litellm:\(toolName)"
    }
}

// MARK: - Fixture Storage

// Safety: Test-only capture and counter storage, guarded by a lock and only used from
// serialized test runs.
final class MCPFixtureStore: @unchecked Sendable {
    private let lock = NSLock()
    private var headersByPath: [String: [String]] = [:]
    private var counters: [String: Int] = [:]

    func record(path: String, headers: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        headersByPath[path, default: []].append(contentsOf: headers.values)
    }

    func headers(forPath path: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return headersByPath[path] ?? []
    }

    func increment(_ key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let value = (counters[key] ?? 0) + 1
        counters[key] = value
        return value
    }
}

let mcpFixtureStore = MCPFixtureStore()

enum MCPFixtureCapture {
    static func headers(forPath path: String) -> [String] {
        mcpFixtureStore.headers(forPath: path)
    }
}

// MARK: - Fixture URL Protocol

final class MCPFixtureURLProtocol: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        mcpFixtureStore.record(path: url.path, headers: request.allHTTPHeaderFields ?? [:])
        let body = (try? readBody()) ?? Data()
        let path = url.path
        let rpcMethod = Self.rpcMethod(in: body)
        switch (request.httpMethod ?? "GET", path) {
        case ("GET", "/legacy"), ("GET", "/auto-fallback"):
            sendSSEResponse(url: url, events: legacyEvents())
        case ("GET", "/legacy-call"):
            sendSSEResponse(url: url, events: legacyCallEvents())
        case ("POST", "/streamable"), ("POST", "/streamable-sse"):
            sendStreamableResponse(url: url, method: rpcMethod, sseTools: path == "/streamable-sse")
        case ("POST", "/session-loss"):
            sendSessionLossResponse(url: url, method: rpcMethod)
        case ("POST", "/unsupported-schema"):
            sendUnsupportedSchemaResponse(url: url, method: rpcMethod)
        case ("POST", "/tool-error"):
            sendToolErrorResponse(url: url, method: rpcMethod)
        case ("POST", "/auto-fallback"):
            sendStatus(url: url, status: 405, body: Data())
        case ("POST", "/unauthorized"):
            sendStatus(url: url, status: 401, body: Data())
        default:
            sendStatus(url: url, status: 202, body: Data())
        }
    }

    override func stopLoading() {}

    private static func rpcMethod(in body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let method = object["method"] as? String else { return nil }
        return method
    }

    private func readBody() throws -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }

        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count >= 0 else { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
            guard count > 0 else { return body }
            body.append(contentsOf: buffer.prefix(count))
        }
    }

    private func sendSSEResponse(url: URL, events: [String]) {
        guard let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let payload = events.joined(separator: "\n\n") + "\n\n"
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func sendStreamableResponse(url: URL, method: String?, sseTools: Bool) {
        switch method {
        case "initialize":
            sendJSON(url: url, sessionID: "session-streamable", payload: Self.initializeResult)
        case "tools/list":
            if sseTools {
                sendSSEToolsResponse(url: url)
                client?.urlProtocolDidFinishLoading(self)
            } else {
                sendJSON(url: url, sessionID: nil, payload: Self.toolsResult)
            }
        case "tools/call":
            sendJSON(url: url, sessionID: nil, payload: Self.callResult)
        default:
            sendStatus(url: url, status: 202, body: Data())
        }
    }

    private func sendSSEToolsResponse(url: URL) {
        guard let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("data: \(Self.toolsResult)\n\n".utf8))
    }

    private func sendSessionLossResponse(url: URL, method: String?) {
        switch method {
        case "initialize":
            sendJSON(url: url, sessionID: "session-loss", payload: Self.initializeResult)
        case "notifications/initialized":
            sendStatus(url: url, status: 202, body: Data())
        default:
            let count = mcpFixtureStore.increment("session-loss-tools-list")
            if count == 1 {
                sendStatus(url: url, status: 404, body: Data())
            } else {
                sendJSON(url: url, sessionID: nil, payload: Self.toolsResult)
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    private func sendUnsupportedSchemaResponse(url: URL, method: String?) {
        if method == "initialize" {
            sendJSON(url: url, sessionID: "session-unsupported", payload: Self.initializeResult)
            return
        }
        let result = #"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"echo","#
            + #""description":"Echo","inputSchema":"tool_input_schema"}]}}"#
        sendJSON(url: url, sessionID: nil, payload: result)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func sendToolErrorResponse(url: URL, method: String?) {
        if method == "initialize" {
            sendJSON(url: url, sessionID: "session-tool-error", payload: Self.initializeResult)
            return
        }
        let result = #"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","#
            + #""text":"boom"}],"isError":true}}"#
        sendJSON(url: url, sessionID: nil, payload: result)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func sendJSON(url: URL, sessionID: String?, payload: String) {
        var headerFields: [String: String] = ["Content-Type": "application/json"]
        if let sessionID { headerFields["Mcp-Session-Id"] = sessionID }
        guard let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headerFields
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func sendStatus(url: URL, status: Int, body: Data) {
        var headerFields: [String: String] = [:]
        if status == 200 { headerFields["Content-Type"] = "application/json" }
        guard let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headerFields
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty {
            client?.urlProtocol(self, didLoad: body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    private func legacyEvents() -> [String] {
        [
            "event: endpoint\ndata: https://fixture.test/messages?sessionId=abc",
            "data: \(Self.initializeResult)",
            "data: \(Self.toolsResult)"
        ]
    }

    private func legacyCallEvents() -> [String] {
        [
            "event: endpoint\ndata: https://fixture.test/messages?sessionId=abc",
            "data: \(Self.initializeResult)",
            "data: \(Self.callResult)"
        ]
    }

    static var initializeResult: String {
        #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","#
            + #""capabilities":{},"serverInfo":{"name":"fixture","version":"1.0"}}}"#
    }

    static var toolsResult: String {
        #"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"echo","description":"Echo","#
            + #""inputSchema":{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]}}]}}"#
    }

    static var callResult: String {
        #"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"hello"}],"isError":false}}"#
    }
}
