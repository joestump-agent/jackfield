//
//  TokenUsage.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 31/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated struct TokenUsage: Equatable, Sendable, Codable {
    // MARK: - Properties

    let promptTokens: Int
    let completionTokens: Int
    let totalTokens: Int
    let generationSeconds: Double?

    // MARK: - Init

    init(
        promptTokens: Int = 0,
        completionTokens: Int = 0,
        totalTokens: Int = 0,
        generationSeconds: Double? = nil
    ) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
        self.generationSeconds = generationSeconds
    }

    // MARK: - Properties

    /// Completion tokens per second as observed by the client, when both a token count and a
    /// measured generation time are available.
    var tokensPerSecond: Double? {
        guard completionTokens > 0, let generationSeconds, generationSeconds > 0 else { return nil }
        return Double(completionTokens) / generationSeconds
    }
}

/// Tracks the time a completion spends generating output as observed by the client. Streaming
/// completions start at the first content or reasoning delta; buffered completions start when the
/// request is sent.
nonisolated struct GenerationTimer: Sendable {
    private let clock = ContinuousClock()
    private(set) var startedAt: ContinuousClock.Instant?

    // MARK: - Functions

    mutating func start() {
        guard startedAt == nil else { return }
        startedAt = clock.now
    }

    func elapsedSeconds() -> Double? {
        guard let startedAt else { return nil }
        let elapsed = clock.now - startedAt
        let components = elapsed.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
