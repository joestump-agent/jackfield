//
//  MockUpdateConversationMetadataUseCase.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Safety: calls and results are confined to the serialized @MainActor test that owns this double.
final class MockUpdateConversationMetadataUseCase: UpdateConversationMetadataProtocol, @unchecked Sendable {
    var executeCallCount = 0
    var result: Conversation?
    var error: Error?

    func execute(
        conversationId: UUID,
        isAutomaticRun: Bool
    ) async throws -> Conversation? {
        executeCallCount += 1
        if let error { throw error }
        return result
    }
}
