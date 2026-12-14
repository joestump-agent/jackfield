//
//  DirectMCPRepositoryTests.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class DirectMCPRepositoryTests: XCTestCase {
    // MARK: - Streamable HTTP

    func test_fetchTools_streamableJSONResponse_stampsServerIdentity() async throws {
        // Given
        let configuration = personalConfiguration(transport: .streamableHTTP)
        let sut = makeRepository(configuration: configuration)

        // When
        let tools = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        XCTAssertEqual(tools.map(\.name), ["echo"])
        XCTAssertEqual(tools.first?.serverId, configuration.id.uuidString)
        XCTAssertEqual(tools.first?.serverName, "Fixture")
        XCTAssertEqual(tools.first?.inputSchema?.required, ["text"])
        XCTAssertTrue(tools.first?.isInputSchemaSupported == true)
    }

    func test_fetchTools_streamableSSEResponse_returnsTools() async throws {
        // Given
        let configuration = personalConfiguration(
            transport: .streamableHTTP, url: "https://fixture.test/streamable-sse"
        )
        let sut = makeRepository(configuration: configuration)

        // When
        let tools = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        XCTAssertEqual(tools.map(\.name), ["echo"])
    }

    func test_executeTool_streamable_returnsJoinedText() async throws {
        // Given
        let configuration = personalConfiguration(transport: .streamableHTTP)
        let sut = makeRepository(configuration: configuration)

        // When
        let result = try await sut.executeTool(
            serverId: configuration.id.uuidString, toolName: "echo", arguments: #"{"text":"hi"}"#
        )

        // Then
        XCTAssertEqual(result, "hello")
    }

    func test_executeTool_reportsServerToolError() async throws {
        // Given
        let configuration = personalConfiguration(
            transport: .streamableHTTP, url: "https://fixture.test/tool-error"
        )
        let sut = makeRepository(configuration: configuration)

        // When
        do {
            _ = try await sut.executeTool(
                serverId: configuration.id.uuidString, toolName: "echo", arguments: #"{"text":"hi"}"#
            )
            XCTFail("Expected tool error")
        } catch let error as APIError {
            // Then
            guard case .toolExecutionFailed = error else {
                return XCTFail("Expected toolExecutionFailed, got \(error)")
            }
        }
    }

    func test_sessionLoss_reinitializesAndRetries() async throws {
        // Given
        let configuration = personalConfiguration(
            transport: .streamableHTTP, url: "https://fixture.test/session-loss"
        )
        let sut = makeRepository(configuration: configuration)

        // When
        let tools = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        XCTAssertEqual(tools.map(\.name), ["echo"])
        let session = await sut.sessionStoreSession(serverId: configuration.id.uuidString)
        XCTAssertEqual(session?.sessionID, "session-loss")
    }

    // MARK: - Legacy HTTP + SSE

    func test_fetchTools_legacySSE_returnsTools() async throws {
        // Given
        let configuration = personalConfiguration(transport: .legacySSE, url: "https://fixture.test/legacy")
        let sut = makeRepository(configuration: configuration)

        // When
        let tools = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        XCTAssertEqual(tools.map(\.name), ["echo"])
        XCTAssertEqual(tools.first?.serverName, "Fixture")
    }

    func test_executeTool_legacySSE_returnsJoinedText() async throws {
        // Given
        let configuration = personalConfiguration(
            transport: .legacySSE, url: "https://fixture.test/legacy-call"
        )
        let sut = makeRepository(configuration: configuration)

        // When
        let result = try await sut.executeTool(
            serverId: configuration.id.uuidString, toolName: "echo", arguments: #"{"text":"hi"}"#
        )

        // Then
        XCTAssertEqual(result, "hello")
    }

    func test_autoTransport_fallsBackToLegacyOn405() async throws {
        // Given
        let configuration = personalConfiguration(transport: .auto, url: "https://fixture.test/auto-fallback")
        let sut = makeRepository(configuration: configuration)

        // When
        let tools = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        XCTAssertEqual(tools.map(\.name), ["echo"])
    }

    // MARK: - Authentication

    func test_bearerToken_sendsAuthorizationHeader() async throws {
        // Given
        let configuration = personalConfiguration(transport: .streamableHTTP, authType: .bearerToken)
        let keychain = MockKeychainManager()
        keychain.setMCPServerBearerToken("token-1", serverId: configuration.id.uuidString)
        let sut = makeRepository(configuration: configuration, keychain: keychain)

        // When
        _ = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        let headers = MCPFixtureCapture.headers(forPath: "/streamable")
        XCTAssertTrue(headers.contains { $0.lowercased().hasPrefix("bearer token-1") })
    }

    func test_bearerTokenUnauthorized_throws() async throws {
        // Given
        let configuration = personalConfiguration(
            transport: .streamableHTTP, authType: .bearerToken, url: "https://fixture.test/unauthorized"
        )
        let keychain = MockKeychainManager()
        keychain.setMCPServerBearerToken("token-1", serverId: configuration.id.uuidString)
        let sut = makeRepository(configuration: configuration, keychain: keychain)

        // When
        do {
            _ = try await sut.fetchTools(serverId: configuration.id.uuidString)
            XCTFail("Expected unauthorized")
        } catch let error as APIError {
            // Then
            XCTAssertEqual(error, .unauthorized)
        }
    }

    func test_missingBearerToken_throwsCredentialsMissing() async throws {
        // Given
        let configuration = personalConfiguration(transport: .streamableHTTP, authType: .bearerToken)
        let sut = makeRepository(configuration: configuration)

        // When
        do {
            _ = try await sut.fetchTools(serverId: configuration.id.uuidString)
            XCTFail("Expected credentials missing")
        } catch let error as DirectMCPError {
            // Then
            XCTAssertEqual(error, .credentialsMissing)
        }
    }

    func test_oauthWithoutStoredCredentials_throwsCredentialsMissing() async throws {
        // Given
        let configuration = personalConfiguration(transport: .streamableHTTP, authType: .oauth)
        let sut = makeRepository(configuration: configuration)

        // When
        do {
            _ = try await sut.fetchTools(serverId: configuration.id.uuidString)
            XCTFail("Expected credentials missing")
        } catch let error as DirectMCPError {
            // Then
            XCTAssertEqual(error, .credentialsMissing)
        }
    }

    // MARK: - Routing And Mapping

    func test_fetchServers_delegatesToLiteLLM() async throws {
        // Given
        let configuration = personalConfiguration(transport: .streamableHTTP)
        let sut = makeRepository(
            configuration: configuration,
            litellmServers: [MCPServerInfo(
                serverId: "srv-1", serverName: "GitHub", description: nil, allowedTools: nil
            )]
        )

        // When
        let servers = try await sut.fetchServers()

        // Then
        XCTAssertEqual(servers.map(\.serverId), ["srv-1"])
    }

    func test_fetchTools_routesUnknownServerIdToLiteLLM() async throws {
        // Given
        let configuration = personalConfiguration(transport: .streamableHTTP)
        let sut = makeRepository(
            configuration: configuration,
            litellmTools: [MCPToolInfo(
                name: "litellm_tool", description: nil, serverId: "", serverName: "", inputSchema: nil
            )]
        )

        // When
        let tools = try await sut.fetchTools(serverId: "srv-1")

        // Then
        XCTAssertEqual(tools.map(\.name), ["litellm_tool"])
    }

    func test_mapTools_unsupportedSchemaShape_marksUnsupported() async throws {
        // Given
        let configuration = personalConfiguration(
            transport: .streamableHTTP, url: "https://fixture.test/unsupported-schema"
        )
        let sut = makeRepository(configuration: configuration)

        // When
        let tools = try await sut.fetchTools(serverId: configuration.id.uuidString)

        // Then
        XCTAssertEqual(tools.map(\.name), ["echo"])
        XCTAssertNil(tools.first?.inputSchema)
        XCTAssertEqual(tools.first?.isInputSchemaSupported, false)
    }

    // MARK: - Helpers

    private func personalConfiguration(
        transport: MCPServerTransport = .streamableHTTP,
        authType: MCPServerAuthType = .none,
        url: String = "https://fixture.test/streamable"
    ) -> MCPServerConfiguration {
        MCPServerConfiguration(
            id: UUID(),
            displayName: "Fixture",
            url: url,
            transport: transport,
            authType: authType,
            updatedAt: Date(timeIntervalSince1970: 1_000)
        )
    }

    private func makeRepository(
        configuration: MCPServerConfiguration,
        keychain: MockKeychainManager = MockKeychainManager(),
        litellmServers: [MCPServerInfo] = [],
        litellmTools: [MCPToolInfo] = []
    ) -> DirectMCPRepository {
        let settings = MockSettingsManager()
        settings.personalMCPServers = [configuration]
        let litellmRepository = FixtureLiteLLMRepository(servers: litellmServers, tools: litellmTools)
        return DirectMCPRepository(
            litellmRepository: litellmRepository,
            session: makeSession(),
            settingsManager: settings,
            keychainManager: keychain
        )
    }

    private func makeSession() -> URLSession {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MCPFixtureURLProtocol.self]
        return URLSession(configuration: sessionConfiguration)
    }
}

extension DirectMCPRepository {
    func sessionStoreSession(serverId: String) async -> DirectMCPSession? {
        await sessionStore.session(serverId: serverId)
    }
}
