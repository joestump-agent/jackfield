//
//  ConstantsURLsTests.swift
//  openclient-llm-test
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ConstantsURLsTests: XCTestCase {
    func test_legalURLs_pointToPagesOnTheWebsite() throws {
        // Given
        let website = try XCTUnwrap(Constants.URLs.website)

        // When
        let privacyPolicy = try XCTUnwrap(Constants.URLs.privacyPolicy)
        let termsOfUse = try XCTUnwrap(Constants.URLs.termsOfUse)

        // Then
        XCTAssertEqual(website.scheme, "https")
        XCTAssertEqual(privacyPolicy.deletingLastPathComponent(), website.appending(path: "legal/"))
        XCTAssertEqual(termsOfUse.deletingLastPathComponent(), website.appending(path: "legal/"))
        XCTAssertNotNil(privacyPolicy.lastPathComponent.wholeMatch(of: /privacy-app-[a-z]{2}\.html/))
        XCTAssertNotNil(termsOfUse.lastPathComponent.wholeMatch(of: /terms-app-[a-z]{2}\.html/))
    }
}
