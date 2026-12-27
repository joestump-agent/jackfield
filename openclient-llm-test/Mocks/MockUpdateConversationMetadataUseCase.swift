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
    var executionGate: MetadataUpdateExecutionGate?
    var onExecutionStarted: (() -> Void)?

    func execute(
        conversationId: UUID,
        isAutomaticRun: Bool
    ) async throws -> Conversation? {
        executeCallCount += 1
        onExecutionStarted?()
        if let executionGate { await executionGate.wait() }
        if let error { throw error }
        return result
    }
}

actor MetadataUpdateExecutionGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var resumeRequested = false

    func wait() async {
        if resumeRequested {
            resumeRequested = false
            return
        }
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func resume() {
        if let continuation {
            self.continuation = nil
            continuation.resume()
        } else {
            resumeRequested = true
        }
    }
}
