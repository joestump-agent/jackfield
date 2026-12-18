//
//  ToolRegistryTests+Contacts.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

extension ToolRegistryTests {
    func test_default_contactAccessGranted_advertisesLookupContact() {
        // Given
        let sut = ToolRegistry.default(contactTool: LookupContactTool(isAuthorized: { true }))

        // When
        let names = sut.definitions.map(\.function.name)

        // Then
        XCTAssertTrue(names.contains("lookup_contact"))
    }

    func test_definitions_contactAccessDenied_hidesLookupContact() {
        // Given
        let settings = MockSettingsManager()
        let tool = LookupContactTool(isAuthorized: { false })
        let sut = ToolRegistry(tools: [ConfiguredBuiltInTool(tool: tool, settingsManager: settings)])

        // When
        let definitions = sut.definitions

        // Then
        XCTAssertFalse(definitions.contains { $0.function.name == "lookup_contact" })
    }

    func test_definitions_lookupContactDisabled_hidesLookupContact() {
        // Given
        let settings = MockSettingsManager()
        settings.disabledBuiltInTools = [.lookupContact]
        let tool = LookupContactTool(isAuthorized: { true })
        let sut = ToolRegistry(tools: [ConfiguredBuiltInTool(tool: tool, settingsManager: settings)])

        // When
        let definitions = sut.definitions

        // Then
        XCTAssertFalse(definitions.contains { $0.function.name == "lookup_contact" })
    }
}
