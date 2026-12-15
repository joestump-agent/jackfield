//
//  SettingsRowStatusTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SettingsRowStatusTests: XCTestCase {
    // MARK: - Tests

    func test_server_emptyAddress_saysNotConfigured() {
        // When
        let status = SettingsRowStatus.server(address: "  ")

        // Then
        XCTAssertEqual(status, String(localized: "Not Configured"))
    }

    func test_server_addressWithHost_showsTheHost() {
        // When
        let status = SettingsRowStatus.server(address: "https://litellm.example.com/v1")

        // Then
        XCTAssertEqual(status, "litellm.example.com")
    }

    func test_server_addressWithPort_keepsThePort() {
        // When
        let status = SettingsRowStatus.server(address: "http://localhost:4000")

        // Then
        XCTAssertEqual(status, "localhost:4000")
    }

    func test_server_addressWithoutScheme_showsTheAddressAsTyped() {
        // When
        let status = SettingsRowStatus.server(address: " litellm.example.com/v1 ")

        // Then
        XCTAssertEqual(status, "litellm.example.com/v1")
    }

    func test_cloudSync_enabledOrDisabled_saysOnOrOff() {
        // Then
        XCTAssertEqual(SettingsRowStatus.cloudSync(isEnabled: true), String(localized: "On"))
        XCTAssertEqual(SettingsRowStatus.cloudSync(isEnabled: false), String(localized: "Off"))
    }

    func test_agents_signedOut_saysNotSignedIn() {
        // When
        let status = SettingsRowStatus.agents(isSignedIn: false, principalLabel: "joe")

        // Then
        XCTAssertEqual(status, String(localized: "Not Signed In"))
    }

    func test_agents_signedIn_showsTheUser() {
        // When
        let status = SettingsRowStatus.agents(isSignedIn: true, principalLabel: "joe")

        // Then
        XCTAssertEqual(status, "joe")
    }

    func test_agents_signedInWithoutLabel_saysUnknownUser() {
        // When
        let status = SettingsRowStatus.agents(isSignedIn: true, principalLabel: "")

        // Then
        XCTAssertEqual(status, String(localized: "Unknown user"))
    }
}
