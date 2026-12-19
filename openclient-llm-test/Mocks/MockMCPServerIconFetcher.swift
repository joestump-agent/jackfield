//
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
//

import Foundation
@testable import openclient_llm

/// Serves canned icon downloads per URL and records the requests made in order.
actor MockMCPServerIconFetcher: MCPServerIconFetching {
    private var results: [URL: Result<Data, any Error>] = [:]
    private(set) var requestedURLs: [URL] = []

    func stub(_ result: Result<Data, any Error>, for url: URL) {
        results[url] = result
    }

    func stubNotFound(for url: URL) {
        results[url] = .failure(MCPServerIconFetchError.httpStatus(404))
    }

    func fetch(_ request: MCPServerIconRequest) async throws -> Data {
        requestedURLs.append(request.url)
        guard let result = results[request.url] else { throw MCPServerIconFetchError.httpStatus(404) }
        return try result.get()
    }
}
