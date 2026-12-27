//
//  MCPServerIconLoader.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - MCPServerIconPayload

nonisolated enum MCPServerIconPayload: Equatable, Sendable {
    case vector(SVGPathGeometry)
    case bitmap(Data)
}

// MARK: - MCPServerIconFetchError

nonisolated enum MCPServerIconFetchError: Error, Equatable {
    case invalidResponse
    case httpStatus(Int)
    case unexpectedContentType
    case tooLarge
    case invalidContent
}

// MARK: - MCPServerIconFetching

nonisolated protocol MCPServerIconFetching: Sendable {
    func fetch(_ request: MCPServerIconRequest) async throws -> Data
}

// MARK: - MCPServerIconURLSessionFetcher

/// Downloads one icon from its public CDN. It never shares cookies, credentials, or server headers
/// with the app's configured LiteLLM server.
nonisolated final class MCPServerIconURLSessionFetcher: MCPServerIconFetching {
    nonisolated static let maximumContentSize = 524_288

    private let session: URLSession

    nonisolated init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.urlCache = URLCache(memoryCapacity: 4_194_304, diskCapacity: 0)
        session = URLSession(configuration: configuration)
    }

    nonisolated func fetch(_ request: MCPServerIconRequest) async throws -> Data {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpShouldHandleCookies = false
        let (data, response) = try await session.data(for: urlRequest)
        guard let httpResponse = response as? HTTPURLResponse else { throw MCPServerIconFetchError.invalidResponse }
        guard httpResponse.statusCode == 200 else {
            throw MCPServerIconFetchError.httpStatus(httpResponse.statusCode)
        }
        let mediaType = (httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "")
            .split(separator: ";")
            .first?
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
        let expectedMediaType: String
        switch request.library {
        case .simpleIcons: expectedMediaType = "image/svg+xml"
        case .selfhSt: expectedMediaType = "image/png"
        }
        guard mediaType == expectedMediaType else { throw MCPServerIconFetchError.unexpectedContentType }
        guard data.count <= Self.maximumContentSize else { throw MCPServerIconFetchError.tooLarge }
        return data
    }
}

// MARK: - MCPServerIconLoader

/// Resolves icon references to renderable payloads, trying each candidate of a reference in order and
/// remembering the outcome, including misses, for the lifetime of the process.
actor MCPServerIconLoader {
    nonisolated static let shared = MCPServerIconLoader()

    private let fetcher: any MCPServerIconFetching
    private var cache: [MCPServerIconReference: MCPServerIconPayload?] = [:]
    private var inFlight: [MCPServerIconReference: Task<MCPServerIconPayload?, Error>] = [:]

    init(fetcher: any MCPServerIconFetching = MCPServerIconURLSessionFetcher()) {
        self.fetcher = fetcher
    }

    func payload(for reference: MCPServerIconReference) async -> MCPServerIconPayload? {
        if let cached = cache[reference] { return cached }
        if let running = inFlight[reference] { return await resolved(running, for: reference) }
        let task = Task { try await resolve(reference) }
        inFlight[reference] = task
        return await resolved(task, for: reference)
    }

    private func resolved(
        _ task: Task<MCPServerIconPayload?, Error>,
        for reference: MCPServerIconReference
    ) async -> MCPServerIconPayload? {
        let result = await task.result
        inFlight[reference] = nil
        guard case .success(let payload) = result else { return nil }
        cache[reference] = payload
        return payload
    }

    private func resolve(_ reference: MCPServerIconReference) async throws -> MCPServerIconPayload? {
        for request in reference.requests {
            try Task.checkCancellation()
            guard let data = try? await fetcher.fetch(request) else { continue }
            switch request.library {
            case .simpleIcons:
                if let geometry = try? SVGPathParser.parse(data: data) {
                    return .vector(geometry)
                }
            case .selfhSt:
                guard Self.isPNG(data) else { continue }
                return .bitmap(data)
            }
        }
        return nil
    }

    private nonisolated static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    }
}
