//
//  MockLiteLLMMemoryURLProtocol.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated struct MockLiteLLMMemoryServer: Sendable {
    struct Row: Sendable {
        var value: String
        var metadata: Data
        var userId = "user"
    }

    var rows: [String: Row] = [:]
    var readOnlyKeys: Set<String> = []
    var writeStatusCode: Int?
    var writeStatusCodes: [String: Int] = [:]
    var readStatusCode: Int?
    /// Off by default, like a key that is limited to the LLM API routes.
    var exposesUser = false
    var writeCount = 0
}

/// In-memory `/v1/memory` server that follows LiteLLM's `memory_endpoints.py`: globally unique keys,
/// arbitrary JSON `metadata`, `404` on missing deletes, and `403` on rows the key may read but not write. All
/// users share one team, and the API key `sk-{user}` selects the user.
/// State is isolated per host, so every test owns a server by using a unique base URL.
nonisolated final class MockLiteLLMMemoryURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: MockLiteLLMMemoryServer] = [:]

    static func withServer<Value>(host: String, _ body: (inout MockLiteLLMMemoryServer) -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        return body(&servers[host, default: MockLiteLLMMemoryServer()])
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockLiteLLMMemoryURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host else { return fail() }
        let body = (try? JSONSerialization.jsonObject(with: readBody())) as? [String: Any] ?? [:]
        let method = request.httpMethod ?? "GET"
        let user = request.value(forHTTPHeaderField: "Authorization")?
            .components(separatedBy: "sk-").last ?? "user"
        let (status, payload) = Self.withServer(host: host) { server in
            url.path.hasSuffix("/user/info")
                ? (server.exposesUser ? 200 : 403, ["user_id": user])
                : Self.respond(to: method, url: url, body: body, user: user, server: &server)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let response = HTTPURLResponse(
                  url: url, statusCode: status, httpVersion: "HTTP/1.1",
                  headerFields: ["Content-Type": "application/json"]
              ) else { return fail() }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    // MARK: - Private

    private static func respond(
        to method: String, url: URL, body: [String: Any], user: String, server: inout MockLiteLLMMemoryServer
    ) -> (Int, [String: Any]) {
        if method == "GET" {
            if let status = server.readStatusCode { return (status, ["detail": "forced"]) }
            return list(url: url, server: server)
        }
        server.writeCount += 1
        if let status = server.writeStatusCode { return (status, ["detail": "forced"]) }
        let key = method == "POST" ? body["key"] as? String ?? "" : url.lastPathComponent
        if let status = server.writeStatusCodes[key] { return (status, ["detail": "forced"]) }
        if method == "POST", server.rows[key] != nil { return (409, ["detail": "exists"]) }
        if server.readOnlyKeys.contains(key) || server.rows[key].map({ $0.userId != user }) == true {
            return (403, ["detail": "no permission"])
        }
        switch method {
        case "DELETE":
            guard server.rows.removeValue(forKey: key) != nil else { return (404, ["detail": "not found"]) }
            return (200, ["key": key, "deleted": true])
        default:
            let metadata = try? JSONSerialization.data(
                withJSONObject: body["metadata"] ?? NSNull(), options: .fragmentsAllowed
            )
            let row = MockLiteLLMMemoryServer.Row(
                value: body["value"] as? String ?? "", metadata: metadata ?? Data("null".utf8), userId: user
            )
            server.rows[key] = row
            return (200, json(key: key, row: row))
        }
    }

    private static func list(url: URL, server: MockLiteLLMMemoryServer) -> (Int, [String: Any]) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        let page = Int(query["page"] ?? "") ?? 1
        let pageSize = Int(query["page_size"] ?? "") ?? 50
        let matches = server.rows.filter { $0.key.hasPrefix(query["key_prefix"] ?? "") }.sorted { $0.key < $1.key }
        let rows = matches.dropFirst((page - 1) * pageSize).prefix(pageSize)
        return (200, ["memories": rows.map { json(key: $0.key, row: $0.value) }, "total": matches.count])
    }

    private static func json(key: String, row: MockLiteLLMMemoryServer.Row) -> [String: Any] {
        let metadata = try? JSONSerialization.jsonObject(with: row.metadata, options: .fragmentsAllowed)
        return [
            "memory_id": UUID().uuidString,
            "key": key,
            "value": row.value,
            "metadata": metadata ?? NSNull(),
            "user_id": row.userId,
            "team_id": NSNull(),
            "created_at": "2026-01-01T00:00:00.123456Z",
            "updated_at": "2026-01-02T00:00:00.123456Z",
        ]
    }

    private func fail() {
        client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
    }

    private func readBody() -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return body }
            body.append(contentsOf: buffer.prefix(count))
        }
    }
}
