//
//  APIClient+Streaming.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension APIClient {
    /// Reads and parses a whole event stream away from the main actor, which only builds the request.
    ///
    /// Finishes `continuation` itself, so the end of a reply does not wait for the main actor either. A
    /// failure is thrown for the caller to map. `URLSession` hands over buffered bytes, so the loop
    /// suspends once a buffer and not once a byte.
    @concurrent
    func receiveEvents(
        of prepared: (request: URLRequest, redirectDelegate: ServerRequestRedirectDelegate?),
        endpoint: String,
        into continuation: AsyncThrowingStream<Data, Error>.Continuation
    ) async throws {
        let (bytes, response) = try await session.bytes(for: prepared.request, delegate: prepared.redirectDelegate)
        try validateResponse(response)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        LogManager.network("← STREAM /\(endpoint) [\(statusCode)] opened")

        var chunkCount = 0
        var parser = ServerSentEventParser()
        for try await byte in bytes {
            guard let payload = try parser.append(byte) else { continue }
            guard !Task.isCancelled else {
                LogManager.debug("Stream cancelled /\(endpoint) after \(chunkCount) chunks")
                break
            }
            if payload.trimmingCharacters(in: .whitespaces) == "[DONE]" {
                LogManager.network("← STREAM /\(endpoint) [DONE] — \(chunkCount) chunks received")
                break
            }
            chunkCount += 1
            continuation.yield(Data(payload.utf8))
        }
        continuation.finish()
    }
}
