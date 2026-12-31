//
//  A2AToolResolverTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// `A2AToolResolver`: what `list_a2a_agents` reports for the saved catalog, and the per-agent
/// permission and sign-in decisions `call_a2a_agent` makes before any network call.
@MainActor
/// Safety: every stored property is written by `setUp` on the main actor before any test runs and
/// only read afterwards on the main actor. The unchecked conformance lets the test's own helper
/// take an `async` argument.
final class A2AToolResolverTests: XCTestCase, @unchecked Sendable {
    // MARK: - Tests — list_a2a_agents

    func test_agentsList_savedCatalog_reportsIdNameSkillsSignInAndPermission() throws {
        // Given
        let resolver = A2AToolResolver(
            agents: [Self.geoAgent, Self.anonymousAgent],
            permissionFor: { agentID in agentID == Self.geoAgent.id ? .alwaysAllow : .ask },
            isSignedIn: { $0.id == Self.geoAgent.id }
        )

        // When
        let output = resolver.agentsList()

        // Then
        XCTAssertEqual(output.agents.count, 2)
        let geo = try XCTUnwrap(output.agents.first)
        XCTAssertEqual(geo.id, Self.geoAgent.id)
        XCTAssertEqual(geo.name, "Geo Agent")
        XCTAssertEqual(geo.description, "Plans routes.")
        XCTAssertEqual(geo.skills, ["Route planning", "traffic-scan"])
        XCTAssertTrue(geo.signInRequired)
        XCTAssertEqual(geo.permission, .alwaysAllow)
        let anonymous = try XCTUnwrap(output.agents.last)
        XCTAssertFalse(anonymous.signInRequired)
        XCTAssertEqual(anonymous.permission, .ask)
    }

    func test_agentsList_skillWithoutName_reportsTheSkillID() throws {
        // Given
        let record = Self.makeRecord(
            id: "agent-unnamed", name: "Unnamed", authentication: .none,
            skills: [A2AAgentSkillRecord(id: "skill-9", name: "", description: "", tags: [])]
        )
        let resolver = A2AToolResolver(agents: [record])

        // When
        let output = resolver.agentsList()

        // Then
        XCTAssertEqual(try XCTUnwrap(output.agents.first).skills, ["skill-9"])
    }

    func test_agentsList_encodesCamelCaseKeysTheContractNames() throws {
        // Given
        let resolver = A2AToolResolver(agents: [Self.geoAgent], permissionFor: { _ in .deny })

        // When
        let data = try JSONEncoder().encode(resolver.agentsList())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let agents = try XCTUnwrap(object["agents"] as? [[String: Any]])

        // Then
        let first = try XCTUnwrap(agents.first)
        XCTAssertEqual(first["id"] as? String, Self.geoAgent.id)
        XCTAssertEqual(first["signInRequired"] as? Bool, true)
        XCTAssertEqual(first["permission"] as? String, "deny")
        XCTAssertNotNil(first["skills"])
    }

    // MARK: - Tests — call_a2a_agent decisions

    func test_resolve_askAndAlwaysAllow_proceedsWithTheRecord() throws {
        // Given
        let askResolver = A2AToolResolver(agents: [Self.anonymousAgent], permissionFor: { _ in .ask })
        let allowResolver = A2AToolResolver(
            agents: [Self.geoAgent], permissionFor: { _ in .alwaysAllow }, isSignedIn: { _ in true }
        )

        // When / Then
        XCTAssertEqual(try askResolver.resolve(agentId: Self.anonymousAgent.id), Self.anonymousAgent)
        XCTAssertEqual(try allowResolver.resolve(agentId: Self.geoAgent.id), Self.geoAgent)
    }

    func test_resolve_denyPermission_stopsWithPermissionDenied() {
        // Given
        let resolver = A2AToolResolver(
            agents: [Self.geoAgent], permissionFor: { _ in .deny }, isSignedIn: { _ in true }
        )

        // When / Then
        assertToolError(try resolver.resolve(agentId: Self.geoAgent.id), .permissionDenied)
    }

    func test_resolve_agentWithoutCredential_stopsWithNotSignedIn() {
        // Given
        let resolver = A2AToolResolver(
            agents: [Self.geoAgent], permissionFor: { _ in .ask }, isSignedIn: { _ in false }
        )

        // When / Then
        assertToolError(try resolver.resolve(agentId: Self.geoAgent.id), .notSignedIn)
    }

    func test_resolve_unknownAgentID_stopsWithAgentNotFound() {
        // Given
        let resolver = A2AToolResolver(agents: [Self.geoAgent])

        // When / Then
        assertToolError(try resolver.resolve(agentId: "no-such-agent"), .agentNotFound)
    }

    func test_resolve_legacyAgentID_findsTheRecordThatCarriedIt() throws {
        // Given
        let record = Self.makeRecord(
            id: "new-id", name: "Legacy", authentication: .none, legacyIDs: ["old-id"]
        )
        let resolver = A2AToolResolver(agents: [record])

        // When / Then
        XCTAssertEqual(try resolver.resolve(agentId: "old-id"), record)
    }

    // MARK: - Private

    nonisolated static let geoAgent = makeRecord(
        id: "agent-geo", name: "Geo Agent", authentication: .openIDConnect,
        skills: [
            A2AAgentSkillRecord(id: "route", name: "Route planning", description: "Plans routes.", tags: []),
            A2AAgentSkillRecord(id: "traffic-scan", name: "", description: "Scans traffic.", tags: [])
        ]
    )

    nonisolated static let anonymousAgent = makeRecord(
        id: "agent-anon", name: "Anonymous Agent", authentication: .none, description: ""
    )

    nonisolated static func makeRecord(
        id: String,
        name: String,
        authentication: A2AAgentAuthentication,
        description: String = "Plans routes.",
        skills: [A2AAgentSkillRecord] = [],
        legacyIDs: [String] = []
    ) -> A2AAgentRecord {
        A2AAgentRecord(
            id: id,
            cardURL: "https://\(id.replacingOccurrences(of: "-", with: "")).example.com/.well-known/agent-card.json",
            endpointURL: "https://\(id.replacingOccurrences(of: "-", with: "")).example.com/rpc",
            tenant: "",
            name: name,
            description: description,
            skills: skills,
            authentication: authentication,
            legacyIDs: legacyIDs
        )
    }

    func assertToolError<T: Sendable>(
        _ expression: @autoclosure @Sendable () throws -> T,
        _ expected: A2AToolError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Given / When
        do {
            _ = try expression()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            // Then
            XCTAssertEqual(error as? A2AToolError, expected, file: file, line: line)
        }
    }
}
