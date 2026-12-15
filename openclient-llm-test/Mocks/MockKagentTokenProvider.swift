//
//  MockKagentTokenProvider.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// Scripted `KagentAccessTokenProvider` that records the tokens it was asked to replace.
@MainActor
final class MockKagentTokenProvider: KagentAccessTokenProvider {
    // MARK: - Properties

    var validToken: String?
    var replacementToken: String?
    var error: Error?
    private(set) var validAccessTokenCallCount = 0
    private(set) var replacedTokens: [String] = []

    // MARK: - Init

    init(validToken: String? = nil, replacementToken: String? = nil) {
        self.validToken = validToken
        self.replacementToken = replacementToken
    }

    // MARK: - Public

    func validAccessToken() async throws -> String {
        validAccessTokenCallCount += 1
        if let error { throw error }
        guard let validToken else { throw KagentAuthError.signInRequired }
        return validToken
    }

    func accessToken(replacing rejectedAccessToken: String) async throws -> String {
        replacedTokens.append(rejectedAccessToken)
        if let error { throw error }
        guard let replacementToken else { throw KagentAuthError.signInRequired }
        return replacementToken
    }
}
