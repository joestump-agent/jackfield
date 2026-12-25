//
//  A2ATurnEngineActivityTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// How a chat that comes back learns what changed in its session while it was away: one cheap
/// check of the session's task statuses, and a transcript read again only when something did.
@MainActor
final class A2ATurnEngineActivityTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var background: MockStreamingBackgroundUseCase!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")
    private let session = KagentSessionSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    /// The newest task status timestamp of the transcript the chat first read.
    private let loadedAt = Date(timeIntervalSince1970: 1_000)
    /// A task status timestamp newer than anything the chat has seen.
    private let changedAt = Date(timeIntervalSince1970: 2_000)

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        background = MockStreamingBackgroundUseCase()
    }

    override func tearDown() async throws {
        repository = nil
        background = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_chatThatComesBack_sessionChangedElsewhere_loadsTheTranscriptAgain() async throws {
        // Given
        repository.willLoad(
            transcript: Self.storedEntries(messages: [
                (messageID: "user-1", role: .user, text: "Hello"),
                (messageID: "a", role: .agent, text: "Found it")
            ]),
            for: session.id,
            lastActivityAt: loadedAt
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // When: another turn happened in the session while the chat was away.
        repository.willFindActivity(changedAt)
        repository.willLoad(
            transcript: Self.storedEntries(messages: [
                (messageID: "user-1", role: .user, text: "Hello"),
                (messageID: "a", role: .agent, text: "Found it"),
                (messageID: "user-2", role: .user, text: "Again?"),
                (messageID: "b", role: .agent, text: "Found it again")
            ]),
            for: session.id,
            lastActivityAt: changedAt
        )
        sut.send(.viewAppeared)
        await waitUntil { sut.blocks.count == 4 }

        // Then: one cheap check asked for what is newer than the last load, and the transcript
        // the check answered for replaced the rows.
        XCTAssertEqual(repository.recordedCalls, ["loadTranscript", "latestTaskStatus", "loadTranscript"])
        XCTAssertEqual(repository.recordedActivityChecks, [loadedAt])
        XCTAssertEqual(sut.blocks.map(\.text), ["Hello", "Found it", "Again?", "Found it again"])
        XCTAssertEqual(sut.latestActivityAt, changedAt)
        XCTAssertEqual(sut.transcript, .loaded)
    }

    func test_chatThatComesBack_sessionUnchanged_keepsItsRows() async throws {
        // Given
        repository.willLoad(
            transcript: Self.storedEntries(messages: [
                (messageID: "user-1", role: .user, text: "Hello"),
                (messageID: "a", role: .agent, text: "Found it")
            ]),
            for: session.id,
            lastActivityAt: loadedAt
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // When
        repository.willFindActivity(nil)
        sut.send(.viewAppeared)
        await settle()

        // Then: one cheap request, and nothing else.
        XCTAssertEqual(repository.recordedCalls, ["loadTranscript", "latestTaskStatus"])
        XCTAssertEqual(repository.recordedActivityChecks, [loadedAt])
        XCTAssertEqual(sut.blocks.count, 2)
        XCTAssertEqual(sut.transcript, .loaded)
    }

    func test_checkFails_theChatKeepsItsRowsQuietly_andTriesAgainNextTime() async throws {
        // Given
        repository.willLoad(
            transcript: Self.storedEntries(messages: [(messageID: "a", role: .agent, text: "Found it")]),
            for: session.id,
            lastActivityAt: loadedAt
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // When
        repository.willFailActivityCheck(with: .transportFailure)
        sut.send(.viewAppeared)
        await settle()

        // Then: the rows stay, and no notice says the check failed.
        XCTAssertEqual(repository.recordedCalls, ["loadTranscript", "latestTaskStatus"])
        XCTAssertEqual(sut.transcript, .loaded)
        XCTAssertFalse(sut.blocks.contains { if case .notice = $0 { true } else { false } })

        // When: the chat comes back again.
        repository.willFindActivity(nil)
        sut.send(.viewAppeared)
        await settle()

        // Then: it asked again.
        XCTAssertEqual(repository.recordedActivityChecks, [loadedAt, loadedAt])
    }

    func test_turnStillStreaming_comingBack_checksNothing() async throws {
        // Given: a turn streaming in an open session whose transcript is already on screen.
        repository.willLoad(
            transcript: Self.storedEntries(messages: [(messageID: "a", role: .agent, text: "Earlier")]),
            for: session.id,
            lastActivityAt: loadedAt
        )
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)
        await waitUntil { sut.streamingBlockID == "task-9:a" }

        // When
        sut.send(.viewAppeared)
        await settle()

        // Then: the turn's own frames keep the chat current, and nothing else is asked.
        XCTAssertEqual(repository.recordedCalls, ["loadTranscript", "streamTurn"])
    }

    func test_comingBackTwice_inOneBreath_checksOnce() async throws {
        // Given
        repository.willLoad(
            transcript: Self.storedEntries(messages: [(messageID: "a", role: .agent, text: "Found it")]),
            for: session.id,
            lastActivityAt: loadedAt
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // When: the chat appears and the scene becomes active, one after the other.
        repository.willFindActivity(nil)
        sut.send(.viewAppeared)
        sut.send(.sceneBecameActive)
        await settle()

        // Then
        XCTAssertEqual(repository.recordedActivityChecks, [loadedAt])
    }

    func test_framesCarryTheWatermarkForward_soTheCheckAsksOnlyForWhatIsNewer() async throws {
        // Given: a turn streamed here, whose frames said how new their statuses were.
        repository.willLoad(
            transcript: Self.storedEntries(messages: [(messageID: "a", role: .agent, text: "Found it")]),
            for: session.id,
            lastActivityAt: loadedAt
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }
        sut.apply(.statusTimestamp(changedAt))

        // When
        repository.willFindActivity(nil)
        sut.send(.viewAppeared)
        await settle()

        // Then
        XCTAssertEqual(repository.recordedActivityChecks, [changedAt])
        XCTAssertEqual(sut.latestActivityAt, changedAt)
    }

    func test_connectionMayHaveDropped_sessionChangedElsewhere_loadsTheTranscriptAgain() async throws {
        // Given: an idle chat whose transcript is on screen.
        repository.willLoad(
            transcript: Self.storedEntries(messages: [(messageID: "a", role: .agent, text: "Found it")]),
            for: session.id,
            lastActivityAt: loadedAt
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // When: a Mac wake or a path handoff the scene never reported, and the session did change.
        repository.willFindActivity(changedAt)
        repository.willLoad(
            transcript: Self.storedEntries(messages: [
                (messageID: "a", role: .agent, text: "Found it"),
                (messageID: "b", role: .agent, text: "While away")
            ]),
            for: session.id,
            lastActivityAt: changedAt
        )
        sut.send(.connectionMayHaveDropped)
        await waitUntil { sut.blocks.count == 2 }

        // Then
        XCTAssertEqual(repository.recordedActivityChecks, [loadedAt])
    }

    func test_connectionMayHaveDropped_twiceInOneBreath_checksOnce() async throws {
        // Given
        repository.willLoad(
            transcript: Self.storedEntries(messages: [(messageID: "a", role: .agent, text: "Found it")]),
            for: session.id,
            lastActivityAt: loadedAt
        )
        let sut = makeSUT()
        sut.send(.viewAppeared)
        await waitUntil { sut.transcript == .loaded }

        // When: a wake and the handoff it causes reach the chat while the first check is in flight.
        repository.willFindActivity(nil)
        sut.send(.connectionMayHaveDropped)
        sut.send(.connectionMayHaveDropped)
        await settle()

        // Then
        XCTAssertEqual(repository.recordedActivityChecks, [loadedAt])
    }

    // MARK: - Private

    private func makeSUT() -> A2ATurnEngine {
        A2ATurnEngine(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: background,
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    /// The entries a stored task's history holds, oldest first.
    private static func storedEntries(
        messages: [(messageID: String, role: A2ARole, text: String)]
    ) -> [KagentTranscriptEntry] {
        messages.map { message in
            .message(
                id: message.messageID, role: message.role == .user ? .user : .agent, text: message.text
            )
        }
    }

    private func settle() async {
        for _ in 0..<400 {
            await Task.yield()
        }
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The view model did not reach the expected state", file: file, line: line)
    }
}
