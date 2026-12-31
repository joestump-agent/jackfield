//
//  FetchMCPToolsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 25/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated struct MCPDiscoveryResult: Sendable {
    let servers: [MCPServerInfo]
    let tools: [MCPToolInfo]
    let errorMessage: String?
    let failedServerIds: Set<String>

    init(
        servers: [MCPServerInfo],
        tools: [MCPToolInfo],
        errorMessage: String? = nil,
        failedServerIds: Set<String> = []
    ) {
        self.servers = servers
        self.tools = tools
        self.errorMessage = errorMessage
        self.failedServerIds = failedServerIds
    }

    func mergingPreviouslyDiscoveredTools(_ previousTools: [MCPToolInfo]) -> [MCPToolInfo] {
        let serversById = servers.reduce(into: [String: MCPServerInfo]()) { result, server in
            result[server.serverId] = server
        }
        let discoveredIds = Set(tools.map(\.id))
        let retainedTools = previousTools.filter { tool in
            guard !discoveredIds.contains(tool.id),
                  failedServerIds.contains(tool.serverId),
                  let server = serversById[tool.serverId] else { return false }
            guard let allowedTools = server.allowedTools else { return true }
            return allowedTools.contains(tool.name)
        }
        var seenIds: Set<String> = []
        return (tools + retainedTools).filter { seenIds.insert($0.id).inserted }
    }
}

protocol FetchMCPToolsUseCaseProtocol: Sendable {
    func execute() async -> MCPDiscoveryResult
}

struct FetchMCPToolsUseCase: FetchMCPToolsUseCaseProtocol {
    // MARK: - Properties

    private let repository: MCPRepositoryProtocol?
    private let settingsManager: SettingsManagerProtocol

    private nonisolated struct ServerTools: Sendable {
        let index: Int
        let server: MCPServerInfo
        let tools: [MCPToolInfo]?
    }

    // MARK: - Init

    init(
        repository: MCPRepositoryProtocol? = nil,
        settingsManager: SettingsManagerProtocol = SettingsManager()
    ) {
        self.repository = repository
        self.settingsManager = settingsManager
    }

    // MARK: - Execute

    func execute() async -> MCPDiscoveryResult {
        if let seeded = AppDataLocation.seededMCPDiscovery { return seeded }
        let empty = MCPDiscoveryResult(servers: [], tools: [])
        let serverBaseURL = settingsManager.getServerBaseURL()
        let apiKey = settingsManager.getAPIKey()
        let customHeaders = settingsManager.getCustomHeaders()
        let authorizationScope = settingsManager.getMCPAuthorizationScope()
        let personalServers = settingsManager.getPersonalMCPServers()
        let repository = repository ?? makeDefaultRepository(
            serverBaseURL: serverBaseURL, apiKey: apiKey, customHeaders: customHeaders
        )
        let hasLiteLLMSource = !serverBaseURL.isEmpty && !authorizationScope.isEmpty
        let hasDirectSource = !personalServers.isEmpty
        guard hasLiteLLMSource || hasDirectSource else { return empty }

        var servers: [MCPServerInfo] = []
        var serverResults: [ServerTools] = []
        if hasDirectSource {
            let directServers = personalServers.map(\.serverInfo)
            serverResults += await discoverTools(for: directServers, repository: repository)
            servers += directServers
        }

        var fallbackErrorMessage: String?
        var unreachableServers: [MCPServerInfo] = []
        if hasLiteLLMSource {
            if let litellmDiscovery = await discoverLiteLLMServers(
                serverBaseURL: serverBaseURL,
                apiKey: apiKey,
                authorizationScope: authorizationScope,
                repository: repository
            ) {
                serverResults += litellmDiscovery.serverResults
                servers += litellmDiscovery.servers
            } else {
                fallbackErrorMessage = String(localized: """
                    MCP tools could not be loaded. Check the server connection and try again.
                    """)
                unreachableServers = previouslyEnabledLiteLLMServers(excluding: personalServers)
            }
        }

        guard !Task.isCancelled,
              isConfigurationCurrent(
                serverBaseURL: serverBaseURL,
                apiKey: apiKey,
                authorizationScope: authorizationScope
              ) else { return empty }
        return makeDiscoveryResult(
            servers: servers + unreachableServers,
            serverResults: serverResults,
            unreachableServerIds: Set(unreachableServers.map(\.serverId)),
            fallbackErrorMessage: fallbackErrorMessage
        )
    }

    private struct LiteLLMDiscovery {
        let servers: [MCPServerInfo]
        let serverResults: [ServerTools]
    }

    private func discoverLiteLLMServers(
        serverBaseURL: String,
        apiKey: String,
        authorizationScope: String,
        repository: MCPRepositoryProtocol
    ) async -> LiteLLMDiscovery? {
        do {
            let litellmServers = try await repository.fetchServers()
            guard !Task.isCancelled,
                  isConfigurationCurrent(
                    serverBaseURL: serverBaseURL,
                    apiKey: apiKey,
                    authorizationScope: authorizationScope
                  ) else { return nil }
            let results = await discoverTools(for: litellmServers, repository: repository)
            return LiteLLMDiscovery(servers: litellmServers, serverResults: results)
        } catch {
            guard !Task.isCancelled else { return nil }
            LogManager.debug("FetchMCPToolsUseCase: LiteLLM MCP not available — \(error.localizedDescription)")
            return nil
        }
    }
}

private extension FetchMCPToolsUseCase {
    /// Reports LiteLLM servers as failed rather than absent while personal servers still load. Publishing a discovery
    /// that omits them would discard the tools the user enabled there.
    private func previouslyEnabledLiteLLMServers(
        excluding personalServers: [MCPServerConfiguration]
    ) -> [MCPServerInfo] {
        guard !personalServers.isEmpty else { return [] }
        let personalServerIds = Set(personalServers.map(\.id.uuidString))
        let enabledServerIds = settingsManager.getEnabledMCPToolIds().compactMap {
            MCPToolInfo.identity(from: $0)?.serverId
        }
        return Set(enabledServerIds).subtracting(personalServerIds).sorted().map { serverId in
            MCPServerInfo(
                serverId: serverId,
                serverName: String(localized: "LiteLLM server"),
                description: nil,
                allowedTools: nil
            )
        }
    }

    private func makeDefaultRepository(
        serverBaseURL: String,
        apiKey: String,
        customHeaders: [ServerHTTPHeader]
    ) -> DirectMCPRepository {
        DirectMCPRepository(litellmRepository: MCPRepository(apiClient: APIClient(
            serverBaseURL: serverBaseURL,
            apiKey: apiKey,
            customHeaders: customHeaders
        )))
    }

    private func makeDiscoveryResult(
        servers: [MCPServerInfo],
        serverResults: [ServerTools],
        unreachableServerIds: Set<String>,
        fallbackErrorMessage: String?
    ) -> MCPDiscoveryResult {
        let discovery = discoveryResult(servers: servers, serverResults: serverResults)
        var errorMessage = discovery.errorMessage
        if let fallbackErrorMessage {
            errorMessage = errorMessage.map { "\($0) \(fallbackErrorMessage)" } ?? fallbackErrorMessage
        }
        return MCPDiscoveryResult(
            servers: discovery.servers,
            tools: discovery.tools,
            errorMessage: errorMessage,
            failedServerIds: discovery.failedServerIds.union(unreachableServerIds)
        )
    }

    private func discoverTools(
        for servers: [MCPServerInfo],
        repository: MCPRepositoryProtocol
    ) async -> [ServerTools] {
        await withTaskGroup(of: ServerTools.self) { group in
            for (index, server) in servers.enumerated() {
                group.addTask {
                    let tools = try? await repository.fetchTools(serverId: server.serverId)
                    return ServerTools(index: index, server: server, tools: tools)
                }
            }
            var results: [ServerTools] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.index < $1.index }
        }
    }

    private func discoveryResult(
        servers: [MCPServerInfo],
        serverResults: [ServerTools]
    ) -> MCPDiscoveryResult {
        var tools: [MCPToolInfo] = []
        var failedServerNames: [String] = []
        var failedServerIds: Set<String> = []
        for result in serverResults {
            guard let discoveredTools = result.tools else {
                failedServerNames.append(result.server.displayName)
                failedServerIds.insert(result.server.serverId)
                continue
            }
            let server = result.server
            tools += discoveredTools
                .map { $0.withServer(server) }
                .filter { tool in
                    // LiteLLM can redact this list; successful tool discovery already enforces server permissions.
                    guard let allowedTools = server.allowedTools, !allowedTools.isEmpty else { return true }
                    return allowedTools.contains(tool.name)
                }
        }
        let errorMessage = failedServerNames.isEmpty ? nil : String(
            localized: "Some MCP servers could not be loaded: \(failedServerNames.joined(separator: ", "))."
        )
        return MCPDiscoveryResult(
            servers: servers,
            tools: tools,
            errorMessage: errorMessage,
            failedServerIds: failedServerIds
        )
    }

    func isConfigurationCurrent(
        serverBaseURL: String,
        apiKey: String,
        authorizationScope: String
    ) -> Bool {
        MCPToolInfo.normalizedServerURL(settingsManager.getServerBaseURL())
            == MCPToolInfo.normalizedServerURL(serverBaseURL)
            && settingsManager.getAPIKey() == apiKey
            && settingsManager.getMCPAuthorizationScope() == authorizationScope
    }
}
