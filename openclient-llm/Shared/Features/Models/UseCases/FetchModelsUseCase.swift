//
//  FetchModelsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol FetchModelsUseCaseProtocol: Sendable {
    var isConfigured: Bool { get }
    /// The catalog last read from the server configured now with its current credentials, if there is one.
    var lastKnownModels: [LLMModel]? { get }
    func execute() async throws -> [LLMModel]
    /// Reads the catalog, and first reports it to `onUsable` when a slower lookup would hold it up.
    func execute(onUsable: ([LLMModel]) -> Void) async throws -> [LLMModel]
}

extension FetchModelsUseCaseProtocol {
    var isConfigured: Bool { true }
    var lastKnownModels: [LLMModel]? { nil }

    func execute(onUsable: ([LLMModel]) -> Void) async throws -> [LLMModel] {
        try await execute()
    }
}

struct FetchModelsUseCase: FetchModelsUseCaseProtocol {
    // MARK: - Properties

    private let repository: ModelsRepositoryProtocol
    private let settingsManager: SettingsManagerProtocol
    private let catalog: ModelCatalogStore
    var isConfigured: Bool { settingsManager.hasValidServerConfiguration() }
    var lastKnownModels: [LLMModel]? {
        let key = catalogKey
        return catalog.models(for: key).map { applyingOverrides(to: $0, serverBaseURL: key.serverBaseURL) }
    }

    // MARK: - Init

    /// - parameter catalog: Where the catalog is kept. Only the app's own repository shares the app's catalog
    ///   by default, so another repository's models never reach it.
    init(
        repository: ModelsRepositoryProtocol? = nil,
        settingsManager: SettingsManagerProtocol = SettingsManager(),
        catalog: ModelCatalogStore? = nil
    ) {
        self.repository = repository ?? ModelsRepository()
        self.settingsManager = settingsManager
        self.catalog = catalog ?? (repository == nil ? .shared : ModelCatalogStore())
    }

    // MARK: - Execute

    func execute() async throws -> [LLMModel] {
        try await execute { _ in }
    }

    /// A catalog of a server or credentials that were replaced meanwhile is dropped, and the one for the
    /// current configuration is read instead.
    func execute(onUsable: ([LLMModel]) -> Void) async throws -> [LLMModel] {
        while true {
            let key = catalogKey
            let serverBaseURL = key.serverBaseURL
            // Without a scope there is no telling whether the credentials changed, so nothing is shared or kept.
            guard !key.authorizationScope.isEmpty else {
                let models = try await fetchCatalog(serverBaseURL: serverBaseURL) {
                    onUsable(applyingOverrides(to: $0, serverBaseURL: serverBaseURL))
                }
                return applyingOverrides(to: models, serverBaseURL: serverBaseURL)
            }
            do {
                for try await update in catalog.updates(for: key, fetch: { onUsable in
                    let models = try await fetchCatalog(serverBaseURL: serverBaseURL) {
                        if key == catalogKey { onUsable($0) }
                    }
                    guard key == catalogKey else { throw CancellationError() }
                    return models
                }) {
                    guard key == catalogKey else { break }
                    switch update {
                    case .usable(let models): onUsable(applyingOverrides(to: models, serverBaseURL: serverBaseURL))
                    case .complete(let models): return applyingOverrides(to: models, serverBaseURL: serverBaseURL)
                    }
                }
            } catch where key != catalogKey {
                LogManager.info("model catalog dropped: the server configuration changed")
            }
            try Task.checkCancellation()
        }
    }
}

// MARK: - Private

private extension FetchModelsUseCase {
    var catalogKey: ModelCatalogStore.Key {
        ModelCatalogStore.Key(
            serverBaseURL: settingsManager.getServerBaseURL(),
            authorizationScope: settingsManager.getMCPAuthorizationScope()
        )
    }

    /// Reads the catalog without the manual capabilities, which can change while it is kept.
    func fetchCatalog(serverBaseURL: String, onUsable: ([LLMModel]) -> Void) async throws -> [LLMModel] {
        async let fetchedInfo = repository.fetchModelInfo()
        var models = try await repository.fetchModels()

        if let modelInfoList = try? await fetchedInfo, !modelInfoList.isEmpty {
            let infoByName = Dictionary(
                modelInfoList.map { ($0.id, $0) },
                uniquingKeysWith: { _, last in last }
            )

            models = models.map { model in
                var updated = model
                if let info = infoByName[model.id] {
                    updated.detectedCapabilities = info.capabilities
                    updated.provider = info.provider
                    updated.mode = info.mode
                    updated.providerName = info.providerName
                    updated.maxInputTokens = info.maxInputTokens
                    updated.maxOutputTokens = info.maxOutputTokens
                    updated.inputCostPerToken = info.inputCostPerToken
                    updated.outputCostPerToken = info.outputCostPerToken
                } else {
                    updated.provider = LLMModel.Provider.from(model.ownedBy)
                }
                return updated
            }
        } else {
            // LiteLLM /model/info not available — try Ollama /api/show enrichment
            onUsable(models.map { model in
                var updated = model.asServerCatalogModel()
                updated.provider = LLMModel.Provider.from(model.ownedBy)
                return updated
            })
            let rootURL = ollamaRootURL(from: serverBaseURL)
            let ollamaDetails = await fetchOllamaDetails(for: models, rootURL: rootURL)

            models = models.map { model in
                var updated = model
                if let detail = ollamaDetails[model.id] {
                    updated.detectedCapabilities = mapOllamaCapabilities(detail.capabilities ?? [])
                    updated.provider = .local
                    updated.providerName = "Ollama"
                    updated.mode = mapOllamaMode(detail.capabilities ?? [])
                } else {
                    updated.provider = LLMModel.Provider.from(model.ownedBy)
                }
                return updated
            }
        }

        return models.map { $0.asServerCatalogModel() }
    }

    func applyingOverrides(to models: [LLMModel], serverBaseURL: String) -> [LLMModel] {
        models.map { model in
            var updated = model
            updated.capabilityOverride = settingsManager.getModelCapabilityOverride(
                for: model.id, serverBaseURL: serverBaseURL
            )
            return updated
        }
    }

    func fetchOllamaDetails(for models: [LLMModel], rootURL: String) async -> [String: OllamaShowResponse] {
        await withTaskGroup(of: (String, OllamaShowResponse?).self) { group in
            for model in models {
                group.addTask {
                    let detail = await repository.fetchOllamaModelDetails(for: model.id, rootURL: rootURL)
                    return (model.id, detail)
                }
            }
            var results: [String: OllamaShowResponse] = [:]
            for await (id, response) in group {
                if let response {
                    results[id] = response
                }
            }
            return results
        }
    }

    func mapOllamaCapabilities(_ capabilities: [String]) -> [LLMModel.Capability] {
        var result: [LLMModel.Capability] = []
        if capabilities.contains("vision") { result.append(.vision) }
        if capabilities.contains("tools") { result.append(.functionCalling) }
        if capabilities.contains("thinking") { result.append(.thinking) }
        if capabilities.contains("audio") { result.append(.audioInput) }
        if capabilities.contains("image") { result.append(.imageGeneration) }
        return result
    }

    func mapOllamaMode(_ capabilities: [String]) -> LLMModel.Mode {
        if capabilities.contains("embed") { return .embedding }
        return .chat
    }

    /// Strips the OpenAI-compatible `/v1` suffix from the base URL so we can
    /// reach Ollama's native endpoints (e.g. `/api/show`) at the server root.
    func ollamaRootURL(from baseURL: String) -> String {
        var url = baseURL.trimmingCharacters(in: .whitespaces)
        if url.hasSuffix("/") { url = String(url.dropLast()) }
        if url.lowercased().hasSuffix("/v1") { url = String(url.dropLast(3)) }
        return url
    }
}
