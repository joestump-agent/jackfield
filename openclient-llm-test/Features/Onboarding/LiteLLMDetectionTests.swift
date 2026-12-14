//
//  LiteLLMDetectionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class LiteLLMDetectionTests: XCTestCase {
    func test_checkLiteLLMHealth_readinessIncludesVersion_detectsLiteLLM() async {
        await assertDetection(host: "detailed.invalid", isLiteLLM: true)
    }

    func test_checkLiteLLMHealth_readinessHidesVersion_detectsLiteLLMFromLiveness() async {
        await assertDetection(host: "low-detail.invalid", isLiteLLM: true)
    }

    func test_checkLiteLLMHealth_otherServerWithHealthEndpoints_isNotLiteLLM() async {
        await assertDetection(host: "other.invalid", isLiteLLM: false)
    }

    func test_checkLiteLLMHealth_livenessIsShuttingDown_isNotLiteLLM() async {
        await assertDetection(host: "draining.invalid", isLiteLLM: false)
    }

    func test_checkLiteLLMHealth_noHealthEndpoints_isNotLiteLLM() async {
        await assertDetection(host: "missing.invalid", isLiteLLM: false)
    }

    // MARK: - Private

    private func assertDetection(
        host: String, isLiteLLM expected: Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HealthFixtureURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let sut = OnboardingRepository(session: session)

        let detected = await sut.checkLiteLLMHealth(serverURL: "https://\(host)")

        XCTAssertEqual(detected, expected, file: file, line: line)
    }
}

// MARK: - HealthFixtureURLProtocol

private final class HealthFixtureURLProtocol: URLProtocol {
    private static let lowDetail = #"{"status":"healthy","db":"connected"}"#

    private static let responses: [String: (status: Int, body: String)] = [
        "detailed.invalid/health/readiness": (200, #"{"status":"healthy","litellm_version":"1.60.0"}"#),
        "low-detail.invalid/health/readiness": (200, lowDetail),
        "low-detail.invalid/health/liveliness": (200, #""I'm alive!""#),
        "other.invalid/health/readiness": (200, lowDetail),
        "other.invalid/health/liveliness": (200, #"{"status":"ok"}"#),
        "draining.invalid/health/readiness": (200, lowDetail),
        "draining.invalid/health/liveliness": (503, #"{"status":"shutting_down"}"#)
    ]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let fixture = Self.responses[host + url.path()] ?? (404, #"{"detail":"Not Found"}"#)
        guard let response = HTTPURLResponse(
            url: url, statusCode: fixture.status, httpVersion: nil, headerFields: nil
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(fixture.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
