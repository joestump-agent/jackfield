//
//  SkillManifestTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SkillManifestTests: XCTestCase {
    func test_initMarkdown_plainAndQuotedScalars_readsNameAndDescription() {
        // Given
        let markdown = """
            ---
            name: 'pdf-tools' # the registry name
            description: "Merges \\"PDF\\" files."
            license: MIT
            ---
            # PDF tools
            """

        // When
        let manifest = SkillManifest(markdown: markdown)

        // Then
        XCTAssertEqual(manifest, SkillManifest(name: "pdf-tools", description: "Merges \"PDF\" files."))
    }

    func test_initMarkdown_foldedBlockAndNestedMapping_foldsLinesAndIgnoresChildren() {
        // Given
        let markdown = """
            ---
            metadata:
              name: not-this-one
            description: >
              Reads spreadsheets

              and writes charts.
            name: charts # comment
            ---
            """

        // When
        let manifest = SkillManifest(markdown: markdown)

        // Then
        XCTAssertEqual(manifest, SkillManifest(name: "charts", description: "Reads spreadsheets\nand writes charts."))
    }

    func test_initMarkdown_literalBlockAndEscapes_keepLineBreaksAsYAMLDoes() {
        // Given: the forms LiteLLM's YAML loader reads differently from a plain join.
        let literal = "---\nname: literal\ndescription: |\n  One line\n    indented\n\n  last\n---\n"
        let escaped = "---\nname: \"escaped\"\ndescription: \"Tab\\there,\\nnew line\" # note\n---\n"
        let plain = "\u{FEFF}---\r\nname: plain\r\ndescription: Starts here\r\n  and continues.\r\n---\r\n"

        // Then
        XCTAssertEqual(SkillManifest(markdown: literal).description, "One line\n  indented\n\nlast")
        XCTAssertEqual(SkillManifest(markdown: escaped).description, "Tab\there,\nnew line")
        XCTAssertEqual(
            SkillManifest(markdown: plain),
            SkillManifest(name: "plain", description: "Starts here and continues.")
        )
    }

    func test_initMarkdown_withoutFrontMatter_returnsAnEmptyManifest() {
        XCTAssertEqual(SkillManifest(markdown: "# Just a heading\nname: nope"), SkillManifest())
    }

    func test_hasValidName_followsLiteLLMsNamingRule() {
        XCTAssertTrue(SkillManifest(name: "pdf-2-text").hasValidName)
        XCTAssertFalse(SkillManifest(name: "PDF").hasValidName)
        XCTAssertFalse(SkillManifest(name: "pdf--text").hasValidName)
        XCTAssertFalse(SkillManifest(name: "-pdf").hasValidName)
        XCTAssertFalse(SkillManifest(name: "pdf_text").hasValidName)
        XCTAssertFalse(SkillManifest(name: String(repeating: "a", count: 65)).hasValidName)
        XCTAssertFalse(SkillManifest().hasValidName)
    }

    func test_isPublishable_descriptionOverTheLimit_isFalse() {
        // Given
        let manifest = SkillManifest(name: "pdf", description: String(repeating: "a", count: 1_025))

        // Then
        XCTAssertFalse(manifest.hasValidDescription)
        XCTAssertFalse(manifest.isPublishable)
        XCTAssertTrue(SkillManifest(name: "pdf", description: "Reads PDFs.").isPublishable)
        // LiteLLM counts Unicode scalars: 600 thumbs with a skin tone are 1,200 of them.
        let thumbs = String(repeating: "👍🏽", count: 600)
        XCTAssertFalse(SkillManifest(name: "pdf", description: thumbs).hasValidDescription)
    }
}
