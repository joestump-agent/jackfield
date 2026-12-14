//
//  OnboardingRepository.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

protocol OnboardingRepositoryProtocol: Sendable {
    func testConnection(serverURL: String, apiKey: String, customHeaders: [ServerHTTPHeader]) async throws
    func checkLiteLLMHealth(serverURL: String, customHeaders: [ServerHTTPHeader]) async -> Bool
}

extension OnboardingRepositoryProtocol {
    func testConnection(serverURL: String, apiKey: String) async throws {
        try await testConnection(serverURL: serverURL, apiKey: apiKey, customHeaders: [])
    }

    func checkLiteLLMHealth(serverURL: String) async -> Bool {
        await checkLiteLLMHealth(serverURL: serverURL, customHeaders: [])
    }
}

struct OnboardingRepository: OnboardingRepositoryProtocol {
    // MARK: - Properties

    private let session: URLSession

    // MARK: - Init

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Public

    func testConnection(serverURL: String, apiKey: String, customHeaders: [ServerHTTPHeader]) async throws {
        guard let url = URL(string: serverURL)?.appendingPathComponent("models") else {
            throw OnboardingRepositoryError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        try ServerHTTPHeader.apply(customHeaders, to: &request)

        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let delegate = customHeaders.isEmpty ? nil : ServerRequestRedirectDelegate.shared
        let (_, response) = try await session.data(for: request, delegate: delegate)

        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw OnboardingRepositoryError.serverUnreachable
        }
    }

    func checkLiteLLMHealth(serverURL: String, customHeaders: [ServerHTTPHeader]) async -> Bool {
        guard let readiness = await healthData(
            path: "health/readiness", serverURL: serverURL, customHeaders: customHeaders
        ), let json = try? JSONSerialization.jsonObject(with: readiness) as? [String: Any] else {
            return false
        }
        if json["litellm_version"] != nil { return true }

        // Newer LiteLLM versions hide `litellm_version` from this public endpoint unless an admin opts in.
        // The public liveness probe still answers with a fixed LiteLLM-specific string.
        guard let liveliness = await healthData(
            path: "health/liveliness", serverURL: serverURL, customHeaders: customHeaders
        ) else {
            return false
        }
        return (try? JSONDecoder().decode(String.self, from: liveliness)) == "I'm alive!"
    }
}

// MARK: - Private

private extension OnboardingRepository {
    /// Returns the body of a successful health response, or `nil` when the server does not answer with HTTP 200.
    func healthData(path: String, serverURL: String, customHeaders: [ServerHTTPHeader]) async -> Data? {
        guard !serverURL.isEmpty, let url = URL(string: serverURL)?.appendingPathComponent(path) else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10

        do {
            try ServerHTTPHeader.apply(customHeaders, to: &request)
            let delegate = customHeaders.isEmpty ? nil : ServerRequestRedirectDelegate.shared
            let (data, response) = try await session.data(for: request, delegate: delegate)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        } catch {
            return nil
        }
    }
}

// MARK: - OnboardingRepositoryError

enum OnboardingRepositoryError: LocalizedError, Sendable {
    case invalidURL
    case serverUnreachable

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            String(localized: "The server URL is not valid.")
        case .serverUnreachable:
            String(localized: "The server is not reachable.")
        }
    }
}
