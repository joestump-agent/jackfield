//
//  MockChatTurnEngine.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// A scripted chat turn engine: records the turns the view model drives and replays configured
/// events or a failure for each of them.
@MainActor
final class MockChatTurnEngine: ChatTurnEngine {
    // MARK: - Configuration

    /// The events every started turn replays before the stream ends.
    var events: [AgentEvent] = []
    /// The error the stream fails with instead of completing, if set.
    var error: Error?
    /// Keeps every started stream open until the view model stops or cancels it, so tests can
    /// exercise stopping a turn under way.
    var holdsStreamOpen = false

    // MARK: - Recorded calls

    private(set) var requests: [ChatTurnRequest] = []
    private(set) var stopCallCount = 0
    private(set) var resumeCallCount = 0
    private(set) var answeredQuestions: [(questionID: UUID, text: String)] = []
    private var openContinuations: [AsyncThrowingStream<AgentEvent, Error>.Continuation] = []

    // MARK: - ChatTurnEngine

    func startTurn(_ request: ChatTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        requests.append(request)
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        let events = self.events
        let error = self.error
        for event in events {
            continuation.yield(event)
        }
        if holdsStreamOpen {
            openContinuations.append(continuation)
            return stream
        }
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
        return stream
    }

    func stopTurn() {
        stopCallCount += 1
        for continuation in openContinuations {
            continuation.finish()
        }
        openContinuations = []
    }

    func resumeTurn() async {
        resumeCallCount += 1
    }

    func answer(questionID: UUID, text: String) {
        answeredQuestions.append((questionID: questionID, text: text))
    }
}
