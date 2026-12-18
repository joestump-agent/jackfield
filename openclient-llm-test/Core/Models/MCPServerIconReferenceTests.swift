//
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
//

import XCTest
@testable import openclient_llm

final class MCPServerIconReferenceTests: XCTestCase {
    // MARK: - Tests

    func test_normalizedName_trimsLowercasesAndCollapsesWhitespace() {
        XCTAssertEqual(MCPServerIconReference.normalizedName("  GitHub "), "github")
        XCTAssertEqual(MCPServerIconReference.normalizedName("Pi\n Hole "), "pi hole")
        XCTAssertEqual(MCPServerIconReference.normalizedName("plex"), "plex")
    }

    func test_normalizedName_rejectsUnusableNames() {
        XCTAssertNil(MCPServerIconReference.normalizedName(""))
        XCTAssertNil(MCPServerIconReference.normalizedName("   "))
        XCTAssertNil(MCPServerIconReference.normalizedName("---"))
        XCTAssertNil(MCPServerIconReference.normalizedName("github/../x"))
        XCTAssertNil(MCPServerIconReference.normalizedName(String(repeating: "a", count: 81)))
    }

    func test_init_offSourceOrInvalidName_returnsNil() {
        XCTAssertNil(MCPServerIconReference(source: .off, name: "github"))
        XCTAssertNil(MCPServerIconReference(source: .automatic, name: "!!!"))
        XCTAssertNotNil(MCPServerIconReference(source: .selfhSt, name: "Plex"))
    }

    func test_slugs_offersCompactAndHyphenatedSpellingsOnce() throws {
        // When
        let multiWord = try XCTUnwrap(MCPServerIconReference(source: .automatic, name: "Google Chrome"))
        let singleWord = try XCTUnwrap(MCPServerIconReference(source: .automatic, name: "GitHub"))
        let hyphenated = try XCTUnwrap(MCPServerIconReference(source: .automatic, name: "pi-hole"))

        // Then
        XCTAssertEqual(multiWord.name, "google chrome")
        XCTAssertEqual(multiWord.slugs, ["googlechrome", "google-chrome"])
        XCTAssertEqual(singleWord.slugs, ["github"])
        XCTAssertEqual(hyphenated.slugs, ["pi-hole"])
    }

    func test_requests_automatic_triesSimpleIconsThenSelfhSt() throws {
        // Given
        let reference = try XCTUnwrap(MCPServerIconReference(source: .automatic, name: "Google Chrome"))

        // When
        let requests = reference.requests

        // Then
        XCTAssertEqual(requests.map(\.url.absoluteString), [
            "https://cdn.simpleicons.org/googlechrome",
            "https://cdn.simpleicons.org/google-chrome",
            "https://cdn.jsdelivr.net/gh/selfhst/icons@main/png/googlechrome.png",
            "https://cdn.jsdelivr.net/gh/selfhst/icons@main/png/google-chrome.png"
        ])
        XCTAssertEqual(requests.map(\.library), [.simpleIcons, .simpleIcons, .selfhSt, .selfhSt])
    }

    func test_requests_explicitSource_onlyUsesThatLibrary() throws {
        XCTAssertEqual(
            try XCTUnwrap(MCPServerIconReference(source: .selfhSt, name: "plex")).requests.map(\.url.absoluteString),
            ["https://cdn.jsdelivr.net/gh/selfhst/icons@main/png/plex.png"]
        )
        XCTAssertEqual(
            try XCTUnwrap(MCPServerIconReference(source: .simpleIcons, name: "plex")).requests.map(\.library),
            [.simpleIcons]
        )
    }

    func test_serverConfiguration_decodesWithoutIconFieldsUsingDefaults() throws {
        // Given
        let json = """
        {"id":"\(UUID().uuidString)","displayName":"GitHub","url":"https://mcp.example.com","transport":"auto",\
        "authType":"none","updatedAt":0}
        """

        // When
        let configuration = try JSONDecoder().decode(MCPServerConfiguration.self, from: Data(json.utf8))

        // Then
        XCTAssertEqual(configuration.iconSource, .automatic)
        XCTAssertNil(configuration.iconName)
        XCTAssertEqual(configuration.iconReference, MCPServerIconReference(source: .automatic, name: "github"))
    }

    func test_serverConfiguration_decodesIconFieldsAndToleratesUnknownSource() throws {
        XCTAssertEqual(
            try configuration(iconSource: "selfhSt", iconName: "Plex").iconSource,
            .selfhSt
        )
        XCTAssertEqual(try configuration(iconSource: "selfhSt", iconName: "Plex").iconName, "Plex")
        XCTAssertEqual(try configuration(iconSource: "futureLibrary", iconName: nil).iconSource, .automatic)
    }

    func test_serverConfiguration_roundTripsIconFields() throws {
        // Given
        var configuration = MCPServerConfiguration(
            id: UUID(),
            displayName: "Plex",
            url: "https://mcp.example.com",
            transport: .auto,
            authType: .none,
            updatedAt: Date(timeIntervalSince1970: 1_000),
            iconSource: .selfhSt,
            iconName: "plex"
        )

        // When
        let decoded = try JSONDecoder().decode(
            MCPServerConfiguration.self,
            from: JSONEncoder().encode(configuration)
        )

        // Then
        XCTAssertEqual(decoded.iconSource, .selfhSt)
        XCTAssertEqual(decoded.iconName, "plex")
        configuration.iconSource = .off
        XCTAssertNil(configuration.iconReference, "Off never resolves an icon")
        configuration.iconSource = .automatic
        configuration.iconName = nil
        XCTAssertEqual(configuration.iconReference?.name, "plex", "Falls back to the display name")
    }

    func test_serverInfo_iconReference_followsTheSanitizedServerName() throws {
        // When
        let info = MCPServerInfo(serverId: "gh", serverName: "GitHub", description: nil, allowedTools: nil)

        // Then
        XCTAssertEqual(try XCTUnwrap(info.iconReference).name, "github")
    }

    // MARK: - Helpers

    private func configuration(iconSource: String, iconName: String?) throws -> MCPServerConfiguration {
        let iconNameField = iconName
            .map { "\"iconName\":\"\($0)\"" }
            ?? "\"iconName\":null"
        let json = """
        {"id":"\(UUID().uuidString)","displayName":"GitHub","url":"https://mcp.example.com","transport":"auto",\
        "authType":"none","updatedAt":0,"iconSource":"\(iconSource)",\(iconNameField)}
        """
        return try JSONDecoder().decode(MCPServerConfiguration.self, from: Data(json.utf8))
    }
}
