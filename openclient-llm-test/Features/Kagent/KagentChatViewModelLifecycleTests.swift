//
//  KagentChatViewModelLifecycleTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import XCTest
@testable import openclient_llm

/// What the chat shows of its open session's lifecycle, and what it refuses to send.
@MainActor
final class KagentChatViewModelLifecycleTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedKagentRepository!
    private let agent = KagentAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder")

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedKagentRepository()
        repository.willCreate(session: summary(state: .ready))
    }

    override func tearDown() async throws {
        repository = nil
        try await super.tearDown()
    }

    // MARK: - Refusing states

    func test_openFailedSession_saysSo_andOffersNoSend() {
        // Given
        let sut = makeSUT(session: summary(
            state: .failed, failureMessage: "the runtime exited with code 137"
        ))

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)

        // Then
        XCTAssertEqual(sut.sessionLifecycleNotice?.text, String(localized: "This chat failed."))
        XCTAssertEqual(sut.sessionLifecycleNotice?.failureReason, "the runtime exited with code 137")
        XCTAssertFalse(sut.canSend)
        XCTAssertTrue(repository.recordedCalls.isEmpty)
        XCTAssertEqual(sut.draft, "Hello")
    }

    func test_openFailedSessionWithRestoringOperation_saysTheServerIsRestoringIt() {
        // Given
        let sut = makeSUT(session: summary(state: .failed, operation: .revert, failureMessage: "Crashed"))

        // Then
        XCTAssertEqual(
            sut.sessionLifecycleNotice?.text,
            String(localized: "This chat failed. The server is restoring its last snapshot.")
        )
    }

    func test_openDeletingSession_saysSo_andOffersNoSend() {
        // Given
        let sut = makeSUT(session: summary(state: .deleting, operation: .delete))

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)

        // Then
        XCTAssertEqual(sut.sessionLifecycleNotice?.text, String(localized: "This chat is being deleted."))
        XCTAssertFalse(sut.canSend)
        XCTAssertTrue(repository.recordedCalls.isEmpty)
    }

    func test_openDeletedSession_saysSo_andOffersNoSend() {
        // Given
        let sut = makeSUT(session: summary(state: .deleted))

        // When
        sut.send(.draftChanged("Hello"))
        sut.send(.sendTapped)

        // Then
        XCTAssertEqual(sut.sessionLifecycleNotice?.text, String(localized: "This chat has been deleted."))
        XCTAssertFalse(sut.canSend)
        XCTAssertTrue(repository.recordedCalls.isEmpty)
    }

    func test_answerSubmitted_whileTheSessionRefusesMessages_sendsNoAnswer() {
        // Given: a failed session whose transcript still ends on a question.
        let sut = makeSUT(session: summary(state: .failed, failureMessage: "Crashed"))
        sut.ask(KagentTurnFixtures.singleRequest)
        XCTAssertTrue(sut.isWaitingForAnswer)

        // When
        sut.send(.answerTapped)
        sut.send(.submitted(["Oslo"]))

        // Then: the question stays parked and the notice stays where the composer was.
        XCTAssertTrue(repository.recordedCalls.isEmpty)
        XCTAssertTrue(sut.isWaitingForAnswer)
        XCTAssertEqual(sut.sessionLifecycleNotice?.text, String(localized: "This chat failed."))
    }

    func test_openReadySessionWithDeleteInProgress_offersNoSend() {
        // Given: the state still reads ready while the server runs the delete.
        let sut = makeSUT(session: summary(state: .ready, operation: .delete))
        sut.send(.draftChanged("Hello"))

        // Then
        XCTAssertTrue(sut.sessionRefusesMessages)
        XCTAssertEqual(sut.sessionLifecycleNotice?.text, String(localized: "This chat is being deleted."))
        XCTAssertFalse(sut.canSend)
    }

    func test_longFailureReason_showsAsOneBoundedLine() throws {
        // Given: a reason well past the bound, with control and bidirectional characters.
        let long = String(repeating: "The runtime crashed repeatedly. ", count: 20)
        let sut = makeSUT(session: summary(state: .failed, failureMessage: "ab\u{0000}\u{202E}c \(long)"))

        // When
        let reason = try XCTUnwrap(sut.sessionLifecycleNotice?.failureReason)

        // Then: bounded to the limit plus the app's own three periods, one plain line.
        XCTAssertEqual(reason.count, KagentSessionSummary.failureMessageLimit + 3)
        XCTAssertTrue(reason.hasSuffix("..."))
        XCTAssertFalse(reason.contains("\u{0000}"))
        XCTAssertFalse(reason.contains("\u{202E}"))
    }

    // MARK: - States that keep the composer

    func test_openSuspendedSession_showsNoNotice_andStillOffersSend() {
        // Given: whether the server wakes a suspended session for a message is not settled, so the
        // chat leaves the composer to the send path and reports the refusal there.
        let sut = makeSUT(session: summary(state: .suspended, operation: .resume))

        // When
        sut.send(.draftChanged("Hello"))

        // Then
        XCTAssertNil(sut.sessionLifecycleNotice)
        XCTAssertTrue(sut.canSend)
    }

    func test_openCreatingSession_showsNoNotice_andStillOffersSend() {
        // Given
        let sut = makeSUT(session: summary(state: .creating, operation: .create))
        sut.send(.draftChanged("Hello"))

        // Then
        XCTAssertNil(sut.sessionLifecycleNotice)
        XCTAssertFalse(sut.sessionRefusesMessages)
        XCTAssertTrue(sut.canSend)
    }

    // MARK: - Changing sessions

    func test_newChatAfterAFailedSession_clearsTheNoticeAndLetsSendAgain() {
        // Given
        let sut = makeSUT(session: summary(state: .failed, failureMessage: "Crashed"))
        sut.send(.draftChanged("Hello"))

        // When
        sut.send(.newChatTapped)

        // Then
        XCTAssertNil(sut.sessionLifecycleNotice)
        XCTAssertTrue(sut.canSend)
    }

    func test_selectingAFailedSessionFromTheHistory_noticesAndBlocksSend() async throws {
        // Given: the chat runs on a ready session.
        let sut = makeSUT(session: summary(state: .ready))
        sut.send(.draftChanged("Hello"))
        XCTAssertTrue(sut.canSend)

        // When: the history hands it a session the server marked failed.
        sut.send(.sessionSelected(summary(state: .failed, failureMessage: "Crashed")))
        sut.send(.draftChanged("Hello"))

        // Then
        XCTAssertEqual(sut.sessionLifecycleNotice?.text, String(localized: "This chat failed."))
        XCTAssertTrue(sut.sessionRefusesMessages)
        XCTAssertFalse(sut.canSend)
    }

    // MARK: - Private

    private func makeSUT(session: KagentSessionSummary? = nil) -> KagentChatViewModel {
        KagentChatViewModel(
            agent: agent, session: session, repository: repository, settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository(), isSignedIn: { true }
        )
    }

    private func summary(
        state: KagentSessionState, operation: KagentSessionOperation = .noOperation, failureMessage: String? = nil
    ) -> KagentSessionSummary {
        KagentSessionSummary(
            id: "s-1", agentID: agent.id, name: "Drafting", state: state, operation: operation,
            updatedAt: nil, failureMessage: failureMessage
        )
    }
}
