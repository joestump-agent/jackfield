//
//  A2AAgentCatalogTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2AAgentCatalogTests: XCTestCase {
    func test_prepareAgent_serverURLFetchesCardAndBuildsPreview() async throws {
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(A2AFixtures.specificationCard.utf8)) }
        )

        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        XCTAssertEqual(draft.name, "GeoSpatial Route Planner Agent")
        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertFalse(draft.skills.isEmpty)
    }

    func test_prepareAgent_openIDConnectSchemeRequiresOIDC() async throws {
        let card = #"""
        {
          "name": "OIDC",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "oidc": {
              "openIdConnectSecurityScheme": {
                "openIdConnectUrl": "https://issuer.example.com/.well-known/openid-configuration"
              }
            }
          },
          "security": [{"oidc": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertEqual(draft.openIDConnectURL, "https://issuer.example.com/.well-known/openid-configuration")
        XCTAssertEqual(draft.openIDConnectHost, "issuer.example.com")
    }

    func test_prepareAgent_openIDConnectWithoutHost_namesNoProviderHost() async throws {
        // Given: a card whose OpenID Connect URL names no host.
        let card = #"""
        {
          "name": "Hostless OIDC",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "oidc": {
              "openIdConnectSecurityScheme": {
                "openIdConnectUrl": "not-a-url"
              }
            }
          },
          "security": [{"oidc": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        // Then: the preview has no provider host to name.
        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertNil(draft.openIDConnectHost)
    }

    func test_prepareAgent_unsupportedSchemeIsRefusedWithReason() async {
        let card = #"""
        {
          "name": "OAuth2",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "oauth": {
              "oauth2SecurityScheme": {
                "oauth2MetadataUrl": "https://issuer.example.com"
              }
            }
          },
          "security": [{"oauth": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        do {
            _ = try await catalog.prepareAgent(urlString: "https://agent.example.com")
            XCTFail("Expected refusal")
        } catch let error as A2AAgentCatalogError {
            guard case .fetchFailed(let message) = error else {
                XCTFail("Wrong error")
                return
            }
            XCTAssertFalse(message.isEmpty)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func test_prepareAgent_credentialAgentOverPlainHTTPIsRefused() async throws {
        // Given: an agent that sends an API key, reached over plain http.
        let card = #"""
        {
          "name": "Plain HTTP",
          "description": "",
          "url": "http://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "http://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "key": {
              "apiKeySecurityScheme": {
                "location": "header",
                "name": "X-Api-Key"
              }
            }
          },
          "security": [{"key": ["read"]}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When / Then: plain http would put the key on the wire in clear text.
        do {
            _ = try await catalog.prepareAgent(urlString: "http://agent.example.com")
            XCTFail("Expected a refusal")
        } catch let error as A2AAgentCatalogError {
            guard case .fetchFailed(let message) = error else {
                XCTFail("Wrong error")
                return
            }
            XCTAssertTrue(message.contains("plain http"), "Unexpected message: \(message)")
        }
    }

    func test_prepareAgent_anonymousAgentOverPlainHTTPIsAccepted() async throws {
        // Given: an agent that sends no credential, reached over plain http.
        let card = #"""
        {
          "name": "Open",
          "description": "",
          "url": "http://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "http://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "security": [{}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "http://agent.example.com")

        // Then
        XCTAssertEqual(draft.authentication, .none)
        XCTAssertEqual(draft.endpoint.url.scheme, "http")
    }

    func test_prepareAgent_requirementNamingAnUndeclaredSchemeIsRefused() async throws {
        // Given: a requirement that names a scheme the card does not declare among its schemes.
        let card = #"""
        {
          "name": "Undeclared",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "oidc": {
              "openIdConnectSecurityScheme": {
                "openIdConnectUrl": "https://issuer.example.com/.well-known/openid-configuration"
              }
            }
          },
          "security": [{"missing": []}, {"oidc": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When / Then: the requirement is refused instead of silently falling back to anonymous.
        do {
            _ = try await catalog.prepareAgent(urlString: "https://agent.example.com")
            XCTFail("Expected a refusal")
        } catch let error as A2AAgentCatalogError {
            guard case .fetchFailed(let message) = error else {
                XCTFail("Wrong error")
                return
            }
            XCTAssertFalse(message.isEmpty)
        }
    }

    func test_prepareAgent_alternativesPastAnEmptyRequirementAreRead() async throws {
        // Given: a requirement list whose first entry is empty and whose second names OIDC.
        let card = #"""
        {
          "name": "Alternatives",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "oidc": {
              "openIdConnectSecurityScheme": {
                "openIdConnectUrl": "https://issuer.example.com/.well-known/openid-configuration"
              }
            }
          },
          "security": [{}, {"oidc": ["openid", "profile"]}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        // Then: the alternative past the empty entry is the one satisfied.
        XCTAssertEqual(draft.authentication, .openIDConnect)
        XCTAssertEqual(draft.openIDConnectURL, "https://issuer.example.com/.well-known/openid-configuration")
        XCTAssertEqual(draft.scopes, ["openid", "profile"])
    }

    func test_prepareAgent_requirementWithSeveralSchemesIsRefused() async throws {
        // Given: one requirement that names an API key and bearer together.
        let card = #"""
        {
          "name": "Several schemes",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "key": {
              "apiKeySecurityScheme": {
                "location": "query",
                "name": "key"
              }
            },
            "bearer": {
              "httpAuthSecurityScheme": {
                "scheme": "bearer"
              }
            }
          },
          "security": [{"key": ["read"], "bearer": []}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When / Then: the agent record carries one credential, so the pair is refused clearly.
        do {
            _ = try await catalog.prepareAgent(urlString: "https://agent.example.com")
            XCTFail("Expected a refusal")
        } catch let error as A2AAgentCatalogError {
            guard case .fetchFailed(let message) = error else {
                XCTFail("Wrong error")
                return
            }
            XCTAssertFalse(message.isEmpty)
        }
    }

    func test_prepareAgent_apiKeySchemeCarriesItsLocationAndScopes() async throws {
        // Given: a card whose requirement names an API key that travels as a query item.
        let card = #"""
        {
          "name": "Keyed",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "securitySchemes": {
            "key": {
              "apiKeySecurityScheme": {
                "location": "query",
                "name": "key"
              }
            }
          },
          "security": [{"key": ["read", "write"]}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        // Then
        XCTAssertEqual(draft.authentication, .apiKey)
        XCTAssertEqual(draft.headerName, "key")
        XCTAssertEqual(draft.apiKeyLocation, "query")
        XCTAssertEqual(draft.scopes, ["read", "write"])
    }

    func test_prepareAgent_emptyRequirementAllowsAnonymous() async throws {
        // Given: a card whose only requirement is empty, which allows anonymous access.
        let card = #"""
        {
          "name": "Anonymous",
          "description": "",
          "url": "https://agent.example.com",
          "version": "1",
          "supportedInterfaces": [{
            "url": "https://agent.example.com/rpc",
            "protocolBinding": "JSONRPC",
            "protocolVersion": "1.0"
          }],
          "skills": [],
          "security": [{}]
        }
        """#
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try A2AAgentCard.decode(Data(card.utf8)) }
        )

        // When
        let draft = try await catalog.prepareAgent(urlString: "https://agent.example.com")

        // Then
        XCTAssertEqual(draft.authentication, .none)
        XCTAssertNil(draft.headerName)
        XCTAssertNil(draft.openIDConnectURL)
    }
}
