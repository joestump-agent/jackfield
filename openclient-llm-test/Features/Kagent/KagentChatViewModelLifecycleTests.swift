//
//  KagentChatViewModelLifecycleTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 22/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// What an agent chat reflects of the lifecycle of the session it holds: the notice a session that
/// will not take a message gets, whether the composer is offered a send, and how starting a new
/// chat or selecting another session moves between those states. The state arrives with the
/// session summary, so the chat asks nothing extra of the server.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs, and only read
/// afterwards on the main actor. The unchecked conformance lets the helpers take `async` arguments.
final class KagentChatViewModelLifecycleTests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var transport: MockA2ATransport!
    private var agent: KagentAgentSummary!
    private var conversationsRepository: MockConversationRepository!

    // MARK: - Setup

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-chat.test")!)
        agent = KagentAgentSummary(
            id: "kagent/coder", namespace: "kagent", name: "coder", description: "Writes code", modelName: nil
        )
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        transport = nil
        agent = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Refusing states

    func test_openFailedSession_saysSo_andOffersNoSend() {
        // Given: a chat opened on a session that failed.
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-failed", state: .failed, operation: .noOperation, failureMessage: nil)
        )
        viewModel.draft = "Hello"

        // Then: the composer is offered no send, and the notice says the session failed.
        XCTAssertFalse(viewModel.canSend)
        XCTAssertTrue(viewModel.sessionRefusesMessages)
        XCTAssertEqual(viewModel.sessionLifecycleNotice?.text, String(localized: "This chat failed."))
        XCTAssertEqual(viewModel.sessionLifecycleNotice?.symbolName, "exclamationmark.triangle")
    }

    func test_openFailedSessionWithRestoringOperation_saysTheServerIsRestoringIt() {
        // Given: a failed session the server is restoring to its last snapshot.
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-restoring", state: .failed, operation: .revert, failureMessage: nil)
        )
        viewModel.draft = "Hello"

        // Then: the notice names the restore, and no send is offered.
        XCTAssertFalse(viewModel.canSend)
        XCTAssertEqual(
            viewModel.sessionLifecycleNotice?.text,
            String(localized: "This chat failed. The server is restoring its last snapshot.")
        )
    }

    func test_openDeletingSession_saysSo_andOffersNoSend() {
        // Given: a chat opened on a session being deleted.
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-deleting", state: .deleting, operation: .noOperation, failureMessage: nil)
        )
        viewModel.draft = "Hello"

        // Then: the notice says the session is going away, and no send is offered.
        XCTAssertFalse(viewModel.canSend)
        XCTAssertEqual(viewModel.sessionLifecycleNotice?.text, String(localized: "This chat is being deleted."))
        XCTAssertEqual(viewModel.sessionLifecycleNotice?.symbolName, "trash")
    }

    func test_openDeletedSession_saysSo_andOffersNoSend() {
        // Given: a chat opened on a session that is gone.
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-deleted", state: .deleted, operation: .noOperation, failureMessage: nil)
        )
        viewModel.draft = "Hello"

        // Then: the notice says the session has been deleted, and no send is offered.
        XCTAssertFalse(viewModel.canSend)
        XCTAssertEqual(viewModel.sessionLifecycleNotice?.text, String(localized: "This chat has been deleted."))
    }

    func test_openReadySessionWithDeleteInProgress_offersNoSend() {
        // Given: a session whose state still reads ready, but whose delete is in progress.
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-ready-deleting", state: .ready, operation: .delete, failureMessage: nil)
        )
        viewModel.draft = "Hello"

        // Then: the delete ends the session wherever the state reads, so no send is offered.
        XCTAssertFalse(viewModel.canSend)
        XCTAssertEqual(viewModel.sessionLifecycleNotice?.text, String(localized: "This chat is being deleted."))
    }

    // MARK: - Tests — States that keep the composer

    func test_openSuspendedSession_showsNoNotice_andStillOffersSend() {
        // Given: a chat opened on a suspended session.
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-suspended", state: .suspended, operation: .noOperation, failureMessage: nil)
        )
        viewModel.draft = "Hello"

        // Then: whether the server wakes it for a message is not settled, so the composer stays.
        XCTAssertTrue(viewModel.canSend)
        XCTAssertFalse(viewModel.sessionRefusesMessages)
        XCTAssertNil(viewModel.sessionLifecycleNotice)
    }

    func test_openCreatingSession_showsNoNotice_andStillOffersSend() {
        // Given: a chat opened on a session still being created.
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-creating", state: .creating, operation: .noOperation, failureMessage: nil)
        )
        viewModel.draft = "Hello"

        // Then: the composer stays.
        XCTAssertTrue(viewModel.canSend)
        XCTAssertFalse(viewModel.sessionRefusesMessages)
        XCTAssertNil(viewModel.sessionLifecycleNotice)
    }

    // MARK: - Tests — Changing sessions

    func test_newChatAfterAFailedSession_clearsTheNoticeAndLetsSendAgain() {
        // Given: a chat opened on a session that failed.
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-failed", state: .failed, operation: .noOperation, failureMessage: "boom")
        )
        viewModel.draft = "Hello"
        XCTAssertFalse(viewModel.canSend)

        // When: a new chat is started.
        viewModel.send(.newChatTapped)

        // Then: the notice is gone, the composer takes the message again, and the draft stays.
        XCTAssertNil(viewModel.session)
        XCTAssertFalse(viewModel.sessionRefusesMessages)
        XCTAssertNil(viewModel.sessionLifecycleNotice)
        XCTAssertTrue(viewModel.canSend)
        XCTAssertEqual(viewModel.draft, "Hello")
    }

    func test_selectingAFailedSession_noticesAndBlocksSend() async throws {
        // Given: an idle chat on a ready session.
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [], "nextPageToken": ""}"#
        )))
        let viewModel = makeViewModel(
            session: makeSession(id: "sess-ready", state: .ready, operation: .noOperation, failureMessage: nil)
        )
        viewModel.draft = "Hello"
        XCTAssertTrue(viewModel.canSend)

        // When: a failed session is selected from the sessions list.
        let failed = makeSession(
            id: "sess-failed", state: .failed, operation: .noOperation, failureMessage: "the model call failed"
        )
        viewModel.send(.sessionSelected(failed))

        // Then: the notice says the session failed and the composer offers no send.
        await waitUntil { viewModel.transcript == .loaded }
        XCTAssertEqual(viewModel.session?.id, "sess-failed")
        XCTAssertFalse(viewModel.canSend)
        XCTAssertEqual(viewModel.sessionLifecycleNotice?.text, String(localized: "This chat failed."))
        XCTAssertEqual(viewModel.sessionLifecycleNotice?.failureReason, "the model call failed")
    }

    // MARK: - Helpers

    private func makeViewModel(session: KagentSessionSummary) -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"),
            tenant: "kagent",
            supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        let repository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent,
            session: session,
            a2aRepository: repository,
            settingsManager: MockSettingsManager(),
            conversationRepository: conversationsRepository
        )
    }

    private func makeSession(
        id: String,
        state: KagentSessionState,
        operation: KagentSessionOperation,
        failureMessage: String?
    ) -> KagentSessionSummary {
        KagentSessionSummary(
            id: id, agentID: "kagent/coder", name: "Session", state: state, operation: operation,
            updatedAt: nil, failureMessage: failureMessage
        )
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
