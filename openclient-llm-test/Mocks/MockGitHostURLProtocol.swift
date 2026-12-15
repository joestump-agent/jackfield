//
//  MockGitHostURLProtocol.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Answers Git host requests from a table of stubbed URLs and records the headers each request carried.
///
/// Tests give every stub a host of their own, so parallel tests never read each other's routes.
final class MockGitHostURLProtocol: URLProtocol {
    struct Route: Sendable {
        let status: Int
        let body: Data
        let headers: [String: String]
    }

    struct RecordedRequest: Sendable {
        let url: URL
        let headers: [String: String]
    }

    // Safety: URL loading calls this class on its own threads; every access to `routes` and `requests`
    // holds `lock`.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [String: Route] = [:]
    nonisolated(unsafe) private static var requests: [RecordedRequest] = []

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockGitHostURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    static func stub(_ url: String, status: Int = 200, body: Data = Data(), headers: [String: String] = [:]) {
        lock.withLock { routes[url] = Route(status: status, body: body, headers: headers) }
    }

    static func recordedRequests(host: String) -> [RecordedRequest] {
        lock.withLock { requests.filter { $0.url.host() == host } }
    }

    static func removeStubs(host: String) {
        lock.withLock {
            routes = routes.filter { URL(string: $0.key)?.host() != host }
            requests.removeAll { $0.url.host() == host }
        }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let route = Self.lock.withLock {
            Self.requests.append(RecordedRequest(url: url, headers: request.allHTTPHeaderFields ?? [:]))
            return Self.routes[url.absoluteString]
        }
        guard let route,
              let response = HTTPURLResponse(
                  url: url, statusCode: route.status, httpVersion: "HTTP/1.1", headerFields: route.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        if (300..<400).contains(route.status), let location = route.headers["Location"],
           let target = URL(string: location) {
            var redirected = request
            redirected.url = target
            client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: route.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
