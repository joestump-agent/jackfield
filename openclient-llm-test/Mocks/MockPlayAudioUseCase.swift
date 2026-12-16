//
//  MockPlayAudioUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Modifications copyright © 2026 Joe Stump.
//

import Foundation
@testable import openclient_llm

@MainActor
final class MockPlayAudioUseCase: PlayAudioUseCaseProtocol {
    // MARK: - Properties

    var playHandler: @MainActor (UUID, @escaping @MainActor () -> Void) async throws -> Void = { _, onStarted in
        onStarted()
    }
    private(set) var playedMessageIds: [UUID] = []
    private(set) var playedData: [Data] = []
    var lastData: Data? { playedData.last }
    private(set) var stopCount = 0
    var pauseResult = true
    var resumeResult = true
    private(set) var pauseCount = 0
    private(set) var resumeCount = 0

    // MARK: - PlayAudioUseCaseProtocol

    func withReadingSession(_ body: @escaping @MainActor () async throws -> Void) async throws {
        try await body()
    }

    func play(data: Data, messageId: UUID, onStarted: @escaping @MainActor () -> Void) async throws {
        playedMessageIds.append(messageId)
        playedData.append(data)
        try await playHandler(messageId, onStarted)
    }

    func pause() -> Bool {
        pauseCount += 1
        return pauseResult
    }

    func resume() -> Bool {
        resumeCount += 1
        return resumeResult
    }

    func stop() {
        stopCount += 1
    }
}
