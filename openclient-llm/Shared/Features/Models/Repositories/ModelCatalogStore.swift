//
//  ModelCatalogStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The chat server's model catalog, kept in memory for every screen that lists models.
///
/// It holds the last catalog, and one request at a time for each server and authorization scope: whoever asks
/// while a request is under way joins it. The request belongs to the store and not to its first caller, so a
/// caller that goes away does not cancel it for the others.
@MainActor
final class ModelCatalogStore {
    // MARK: - Properties

    /// What a catalog is valid for. The scope changes with the server's address, key and headers.
    struct Key: Hashable {
        let serverBaseURL: String
        let authorizationScope: String
    }

    enum Update {
        /// The catalog can be used, and a slower lookup is still adding to it.
        case usable([LLMModel])
        case complete([LLMModel])
    }

    typealias Updates = AsyncThrowingStream<Update, Error>
    typealias Fetch = @MainActor (_ onUsable: ([LLMModel]) -> Void) async throws -> [LLMModel]

    private struct Request {
        var usableModels: [LLMModel]?
        var listeners: [Updates.Continuation]
    }

    static let shared = ModelCatalogStore()

    private var known: (key: Key, models: [LLMModel])?
    private var requests: [Key: Request] = [:]

    // MARK: - Public

    func models(for key: Key) -> [LLMModel]? {
        guard let known, known.key == key else { return nil }
        return known.models
    }

    /// The updates of the request under way for `key`, which `fetch` starts when there is none.
    func updates(for key: Key, fetch: @escaping Fetch) -> Updates {
        let (updates, listener) = Updates.makeStream()
        if let request = requests[key] {
            if let models = request.usableModels { listener.yield(.usable(models)) }
            requests[key]?.listeners.append(listener)
        } else {
            requests[key] = Request(listeners: [listener])
            Task { await run(fetch, for: key) }
        }
        return updates
    }
}

// MARK: - Private

private extension ModelCatalogStore {
    func run(_ fetch: Fetch, for key: Key) async {
        do {
            let models = try await fetch { receiveUsable($0, for: key) }
            known = (key, models)
            for listener in finishRequest(for: key) {
                listener.yield(.complete(models))
                listener.finish()
            }
        } catch {
            for listener in finishRequest(for: key) { listener.finish(throwing: error) }
        }
    }

    /// A catalog that is already known has more to it than an unfinished one, so it stays until the request ends.
    func receiveUsable(_ models: [LLMModel], for key: Key) {
        guard self.models(for: key) == nil else { return }
        known = (key, models)
        requests[key]?.usableModels = models
        for listener in requests[key]?.listeners ?? [] { listener.yield(.usable(models)) }
    }

    func finishRequest(for key: Key) -> [Updates.Continuation] {
        requests.removeValue(forKey: key)?.listeners ?? []
    }
}
