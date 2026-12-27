//
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
//

import XCTest
@testable import openclient_llm

final class MCPServerIconLoaderTests: XCTestCase {
    // MARK: Properties

    private var fetcher: MockMCPServerIconFetcher!
    private var loader: MCPServerIconLoader!
    private let simpleIconsSVG = Data("""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M12 0a12 12 0 0 1 0 24z"/></svg>
    """.utf8)
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        fetcher = MockMCPServerIconFetcher()
        loader = MCPServerIconLoader(fetcher: fetcher)
    }

    override func tearDown() async throws {
        fetcher = nil
        loader = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_payload_simpleIconsMatch_returnsVectorWithoutTryingSelfhSt() async throws {
        // Given
        let reference = try XCTUnwrap(MCPServerIconReference(source: .automatic, name: "GitHub"))
        let url = try XCTUnwrap(reference.requests.first?.url)
        await fetcher.stub(.success(simpleIconsSVG), for: url)

        // When
        let payload = await loader.payload(for: reference)

        // Then
        guard case .vector(let geometry) = payload else {
            return XCTFail("Expected a vector payload, got \(String(describing: payload))")
        }
        XCTAssertEqual(geometry.width, 24)
        XCTAssertEqual(geometry.height, 24)
        XCTAssertEqual(geometry.elements.count, 4)
        XCTAssertEqual(geometry.elements.first, .move(CGPoint(x: 12, y: 0)))
        XCTAssertEqual(geometry.elements.last, .close)
        let requested = await fetcher.requestedURLs
        XCTAssertEqual(requested, [url])
    }

    func test_payload_automaticMissesOnSimpleIcons_fallsBackToSelfhSt() async throws {
        // Given
        let reference = try XCTUnwrap(MCPServerIconReference(source: .automatic, name: "Google Chrome"))
        let urls = reference.requests.map(\.url)
        for url in urls.dropLast() {
            await fetcher.stubNotFound(for: url)
        }
        let pngURL = try XCTUnwrap(urls.first { $0.absoluteString.contains("google-chrome.png") })
        await fetcher.stub(.success(png), for: pngURL)

        // When
        let payload = await loader.payload(for: reference)

        // Then
        XCTAssertEqual(payload, .bitmap(png))
        let requested = await fetcher.requestedURLs
        XCTAssertEqual(requested, urls, "Stops at the first candidate that answers")
    }

    func test_payload_explicitSource_ignoresTheOtherLibrary() async throws {
        // Given
        let reference = try XCTUnwrap(MCPServerIconReference(source: .selfhSt, name: "GitHub"))
        let simpleIconsURL = URL(string: "https://cdn.simpleicons.org/github")
        await fetcher.stub(.success(simpleIconsSVG), for: try XCTUnwrap(simpleIconsURL))

        // When
        let payload = await loader.payload(for: reference)

        // Then
        XCTAssertNil(payload)
        let requested = await fetcher.requestedURLs
        XCTAssertEqual(
            requested.map(\.absoluteString),
            ["https://cdn.jsdelivr.net/gh/selfhst/icons@main/png/github.png"]
        )
    }

    func test_payload_invalidDocument_triesTheNextCandidate() async throws {
        // Given
        let reference = try XCTUnwrap(MCPServerIconReference(source: .simpleIcons, name: "Google Chrome"))
        let urls = reference.requests.map(\.url)
        await fetcher.stub(.success(Data("<html>Not found</html>".utf8)), for: try XCTUnwrap(urls.first))
        await fetcher.stub(.success(simpleIconsSVG), for: try XCTUnwrap(urls.last))

        // When
        let payload = await loader.payload(for: reference)

        // Then
        guard case .vector? = payload else {
            return XCTFail("Expected a vector payload, got \(String(describing: payload))")
        }
        let requested = await fetcher.requestedURLs
        XCTAssertEqual(requested, urls)
    }

    func test_payload_nonPNGFromSelfhSt_isRejected() async throws {
        // Given
        let reference = try XCTUnwrap(MCPServerIconReference(source: .selfhSt, name: "GitHub"))
        await fetcher.stub(.success(simpleIconsSVG), for: try XCTUnwrap(reference.requests.first?.url))

        // When
        let payload = await loader.payload(for: reference)

        // Then
        XCTAssertNil(payload)
    }

    func test_payload_unknownName_returnsNil() async throws {
        let reference = try XCTUnwrap(MCPServerIconReference(source: .automatic, name: "not-a-real-brand-xyz"))
        let payload = await loader.payload(for: reference)
        XCTAssertNil(payload)
    }

    func test_payload_repeatedLookup_servesFromCache() async throws {
        // Given
        let reference = try XCTUnwrap(MCPServerIconReference(source: .simpleIcons, name: "GitHub"))
        let url = try XCTUnwrap(reference.requests.first?.url)
        await fetcher.stub(.success(simpleIconsSVG), for: url)

        // When
        let first = await loader.payload(for: reference)
        let second = await loader.payload(for: reference)
        let other = try XCTUnwrap(MCPServerIconReference(source: .simpleIcons, name: "unknown"))
        let missed = await loader.payload(for: other)

        // Then
        XCTAssertEqual(first, second)
        XCTAssertNotNil(first)
        XCTAssertNil(missed)
        let requested = await fetcher.requestedURLs
        XCTAssertEqual(requested, [url, try XCTUnwrap(other.requests.first?.url)])
    }

    func test_payload_concurrentLookups_shareOneDownload() async throws {
        // Given
        let reference = try XCTUnwrap(MCPServerIconReference(source: .selfhSt, name: "Plex"))
        await fetcher.stub(.success(png), for: try XCTUnwrap(reference.requests.first?.url))

        // When
        let loader = try XCTUnwrap(self.loader)
        let png = png
        async let first = loader.payload(for: reference)
        async let second = loader.payload(for: reference)
        let results = await [first, second]

        // Then
        XCTAssertEqual(results, [.bitmap(png), .bitmap(png)])
        let requested = await fetcher.requestedURLs
        XCTAssertEqual(requested.count, 1)
    }
}
