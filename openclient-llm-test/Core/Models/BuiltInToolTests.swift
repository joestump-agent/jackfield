//
//  BuiltInToolTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class BuiltInToolTests: XCTestCase {
    func test_isDefaultEnabled_everyTool_startsEnabled() {
        // Given / When / Then
        for tool in BuiltInTool.allCases {
            XCTAssertTrue(tool.isDefaultEnabled)
        }
    }

    func test_defaultPermission_readOnlyContactLookup_startsEnabledAndAlwaysAllowed() {
        // Given / When / Then
        XCTAssertEqual(BuiltInTool(rawValue: "lookup_contact"), .lookupContact)
        XCTAssertEqual(BuiltInTool.lookupContact.defaultPermission, .alwaysAllow)
        XCTAssertTrue(BuiltInTool.lookupContact.isDefaultEnabled)
    }

    func test_runningStatus_lookupContact_searchesContacts() {
        // Given / When / Then
        XCTAssertEqual(
            BuiltInTool.lookupContact.runningStatus(modelName: nil),
            String(localized: "Searching contacts...")
        )
        XCTAssertEqual(BuiltInTool.lookupContact.symbolName, "person.crop.rectangle")
    }

    func test_symbolName_everyTool_ownsASymbol() {
        // Given / When / Then
        XCTAssertEqual(BuiltInTool.currentDatetime.symbolName, "clock")
        XCTAssertEqual(BuiltInTool.saveMemory.symbolName, "brain")
        XCTAssertEqual(BuiltInTool.deleteMemory.symbolName, "brain")
        XCTAssertEqual(BuiltInTool.webSearch.symbolName, "globe")
        XCTAssertEqual(BuiltInTool.analyzeImages.symbolName, "photo")
        XCTAssertEqual(BuiltInTool.listImageAttachments.symbolName, "photo")
        XCTAssertEqual(BuiltInTool.generateImage.symbolName, "photo")
        XCTAssertEqual(BuiltInTool.editImage.symbolName, "photo")
    }

    func test_runningStatus_imageToolWithModelName_interpolatesModelName() {
        // Given / When / Then
        XCTAssertEqual(
            BuiltInTool.analyzeImages.runningStatus(modelName: "Vision Specialist"),
            String(localized: "Analyzing images with Vision Specialist...")
        )
        XCTAssertEqual(
            BuiltInTool.generateImage.runningStatus(modelName: "Image Specialist"),
            String(localized: "Generating an image with Image Specialist...")
        )
        XCTAssertEqual(
            BuiltInTool.editImage.runningStatus(modelName: "Image Specialist"),
            String(localized: "Editing an image with Image Specialist...")
        )
    }

    func test_runningStatus_withoutModelName_usesBaseStatus() {
        // Given / When / Then
        XCTAssertEqual(
            BuiltInTool.analyzeImages.runningStatus(modelName: nil),
            String(localized: "Analyzing images...")
        )
        XCTAssertEqual(
            BuiltInTool.webSearch.runningStatus(modelName: nil),
            String(localized: "Searching the web...")
        )
        XCTAssertEqual(
            BuiltInTool.currentDatetime.runningStatus(modelName: nil),
            String(localized: "Getting the current date and time...")
        )
    }

    func test_refreshesContextEstimate_memoryToolsOnly() {
        // Given / When / Then
        XCTAssertTrue(BuiltInTool.saveMemory.refreshesContextEstimate)
        XCTAssertTrue(BuiltInTool.deleteMemory.refreshesContextEstimate)
        for tool in BuiltInTool.allCases where tool != .saveMemory && tool != .deleteMemory {
            XCTAssertFalse(tool.refreshesContextEstimate)
        }
    }

    func test_isImageGenerationTool_generationAndEditingOnly() {
        // Given / When / Then
        XCTAssertTrue(BuiltInTool.generateImage.isImageGenerationTool)
        XCTAssertTrue(BuiltInTool.editImage.isImageGenerationTool)
        for tool in BuiltInTool.allCases where tool != .generateImage && tool != .editImage {
            XCTAssertFalse(tool.isImageGenerationTool)
        }
    }

    func test_isDesktopCodingTool_followsTheHarnessToolNames() {
        // Given / When / Then
        for tool in BuiltInTool.allCases {
            XCTAssertEqual(tool.isDesktopCodingTool, DesktopCodingTools.names.contains(tool.rawValue))
        }
        XCTAssertEqual(DesktopCodingTools.names, ["bash", "read", "write", "edit", "ls", "glob", "grep"])
        XCTAssertFalse(BuiltInTool.currentDatetime.isDesktopCodingTool)
    }

    func test_isSupported_whenCodingToolsUnsupported_excludesCodingToolsOnly() {
        // When / Then
        for tool in BuiltInTool.allCases {
            XCTAssertEqual(tool.isSupported(codingToolsSupported: false), !tool.isDesktopCodingTool)
        }
        let supported = Set(BuiltInTool.supportedCases(codingToolsSupported: false))
        let codingTools = Set(BuiltInTool.allCases.filter(\.isDesktopCodingTool))
        XCTAssertTrue(supported.isDisjoint(with: codingTools))
        XCTAssertEqual(supported.union(codingTools), Set(BuiltInTool.allCases))
    }

    func test_isSupported_whenCodingToolsSupported_includesEveryTool() {
        // When / Then
        for tool in BuiltInTool.allCases {
            XCTAssertTrue(tool.isSupported(codingToolsSupported: true))
        }
        XCTAssertEqual(Set(BuiltInTool.supportedCases(codingToolsSupported: true)), Set(BuiltInTool.allCases))
    }

    func test_isSupported_instance_followsTheBuildFlag() {
        // When / Then
        for tool in BuiltInTool.allCases {
            XCTAssertEqual(tool.isSupported, tool.isSupported(codingToolsSupported: DesktopCodingTools.isSupported))
        }
        XCTAssertEqual(Set(BuiltInTool.supportedCases), Set(BuiltInTool.supportedCases(codingToolsSupported: DesktopCodingTools.isSupported)))
    }

    func test_guidance_everyTool_ownsModelFacingGuidance() {
        // Given / When / Then
        for tool in BuiltInTool.allCases {
            XCTAssertFalse(tool.agentGuidance.isEmpty)
            XCTAssertTrue(tool.agentGuidance.contains(tool.rawValue))
        }
    }
}
