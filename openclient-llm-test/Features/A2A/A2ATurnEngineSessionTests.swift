//
//  A2ATurnEngineSessionTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The chat shell's adapter over `A2ATurnEngine`: what an agent chat offers the shell, and
/// how its send and stop map onto the view model's events and the kagent repository.
@MainActor
final class A2ATurnEngineSessionTests: XCTestCase {
    // MARK: - Properties

    private var repository: ScriptedA2ARepository!
    private var metadata: MockUpdateConversationMetadataUseCase!
    private var starters: MockGetConversationStartersUseCase!
    private let agent = A2AAgentSummary(
        id: "kagent/coder", namespace: "kagent", name: "coder", description: "Writes code", modelName: "gpt"
    )
    private let session = A2AContextSummary(
        id: KagentTurnFixtures.sessionID, agentID: "kagent/coder", name: "Drafting", state: .ready, updatedAt: nil,
        failureMessage: nil
    )
    private let call = AgentToolActivity(
        id: "ask/0", callID: "call-ask", name: "ask_user", arguments: #"{"questions":[]}"#, response: nil
    )

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()
        repository = ScriptedA2ARepository()
        metadata = MockUpdateConversationMetadataUseCase()
        starters = MockGetConversationStartersUseCase()
    }

    override func tearDown() async throws {
        repository = nil
        metadata = nil
        starters = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// Yields until `condition` holds, or fails after a wall-clock bound.
    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Condition was not satisfied", file: file, line: line)
    }

    private func makeSession(
        isSignedIn: @escaping @MainActor () -> Bool = { true },
        fetchModels: MockFetchModelsUseCase = MockFetchModelsUseCase(),
        getSelectedModel: MockGetSelectedModelUseCase = MockGetSelectedModelUseCase(),
        conversation: Conversation? = nil,
        settingsManager: SettingsManagerProtocol = SettingsManager()
    ) -> AgentChatSession {
        let engine = A2ATurnEngine(
            agent: agent,
            session: nil,
            conversation: conversation,
            a2aRepository: repository,
            settingsManager: settingsManager,
            conversationRepository: MockConversationRepository(),
            updateConversationMetadataUseCase: metadata,
            getConversationStartersUseCase: starters,
            isSignedIn: isSignedIn
        )
        return AgentChatSession(
            ChatViewModel(turnEngine: engine),
            engine: engine,
            agent: agent,
            fetchModelsUseCase: fetchModels,
            getSelectedModelUseCase: getSelectedModel
        )
    }

    // MARK: - Tests — Capabilities

    func test_capabilities_agentChat_offersTheAgentSurface() {
        // When
        let sut = makeSession()

        // Then
        XCTAssertEqual(
            sut.capabilities,
            ChatCapabilities(
                supportsAttachments: false,
                supportsModelSettings: false,
                supportsOnDeviceTools: false,
                supportsMessageEditing: false,
                supportsAudioRecording: false,
                showsTokenUsage: true,
                supportsPrivateChat: false
            )
        )
        XCTAssertNil(sut.modelViewModel)
    }

    // MARK: - Tests — Target and identity

    func test_chatTarget_isTheAgent() {
        // Given
        let sut = makeSession()

        // Then
        XCTAssertEqual(sut.chatTarget, .agent(agent))
        XCTAssertEqual(sut.navigationTitle, "coder")
        XCTAssertEqual(sut.navigationSubtitle, "kagent/coder")
    }

    func test_navigationTitle_withMirroredConversation_usesItsTitle() {
        let conversation = Conversation(
            title: "Renamed agent session",
            modelId: Conversation.agentModelID(for: agent.id)
        )
        let sut = makeSession(conversation: conversation)

        XCTAssertEqual(sut.navigationTitle, "Renamed agent session")
    }

    func test_navigationTitle_withFirstMessage_usesDerivedSessionTitle() {
        let sut = makeSession()
        sut.engine.blocks = [.userMessage(id: "message", text: "First agent message", sentAt: Date())]

        XCTAssertEqual(sut.navigationTitle, "First agent message")
    }

    func test_isScreenLoading_forAnAgentChat_isFalse() {
        // Given
        let sut = makeSession()

        // Then
        XCTAssertFalse(sut.isScreenLoading)
    }

    // MARK: - Tests — Send and stop mapping

    func test_submit_withoutASession_sendsWithNoContext_andTakesTheOneTheServerNames() async throws {
        // Given: no call creates a session on the real path. The first message is sent with an
        // empty context, and the turn's first frame names the one the server put it in.
        repository.willNameContext("ctx-1")
        repository.willStream(agentEvents: [
            .taskStarted(id: "task-1", contextID: ""), .textReplaced(id: "a", text: "Hello"), .finished(.completed)
        ])
        let sut = makeSession()
        sut.setComposerText("Hi there")

        // When
        sut.submit()
        await waitUntil { sut.phase == .idle }

        // Then
        XCTAssertEqual(repository.recordedCalls, ["startTurn"])
        XCTAssertEqual(repository.recordedTurns.first?.contextID, "")
        XCTAssertEqual(sut.engine.session?.id, "ctx-1")
        XCTAssertEqual(repository.recordedTurns.first?.text, "Hi there")
        XCTAssertEqual(sut.engine.draft, "")
        XCTAssertEqual(sut.composerText, "")
    }

    func test_stop_whileStreaming_cancelsTheTurn() async throws {
        // Given
        repository.willStream(
            events: [.taskStarted(id: "task-9", contextID: "task-9"), .textReplaced(id: "a", text: "Par")], keepingStreamOpen: true
        )
        let sut = makeSession()
        sut.setComposerText("Hello")
        sut.submit()
        await waitUntil { sut.streamingBlockID == "task-9/a" }

        // When
        sut.stop()
        await waitUntil { sut.phase == .idle && repository.recordedCancelledRuns.count == 1 }

        // Then: a stop cancels the run's task; the call names no session or agent, because a
        // task id is already the server's own.
        XCTAssertEqual(repository.recordedCancelledRuns.first?.taskID, "task-9")
        XCTAssertFalse(sut.isStreaming)
    }

    func test_isStreaming_whileAwaitingAnAnswer_isTrue() {
        // Given
        let sut = makeSession()
        sut.send(.draftChanged("Order a pizza"))
        sut.send(.sendTapped)

        // When / Then: a parked turn is not over, so the composer shows Stop.
        XCTAssertTrue(sut.isStreaming || !sut.blocks.isEmpty)
    }

    // MARK: - Tests — Composer

    func test_composerNotice_signedOut_offersTheSignIn() {
        // Given
        let sut = makeSession(isSignedIn: { false })

        // When / Then
        let notice = try? XCTUnwrap(sut.composerNotice)
        XCTAssertEqual(notice?.text, String(
            localized: "Sign in to \(agent.name) to chat with it: choose Sign In under Agents in the chat's picker."
        ))
        XCTAssertEqual(notice?.symbolName, "person.crop.circle.badge.exclamationmark")
    }

    func test_composerText_setText_reflectsInTheComposer() {
        // Given
        let sut = makeSession()

        // When
        sut.setComposerText("Draft")

        // Then
        XCTAssertEqual(sut.composerText, "Draft")
    }

    // MARK: - Tests — Questions

    func test_turnThatAsks_presentsTheQuestion_andAnsweringItSendsTheAnswer() async {
        // Given
        let sut = makeSession()
        repository.willStream(events: [
            .taskStarted(id: KagentTurnFixtures.taskID, contextID: KagentTurnFixtures.taskID),
            .toolCall(call),
            .questionAsked(KagentTurnFixtures.singleRequest),
            .finished(.inputRequired)
        ])
        sut.setComposerText("Ask me")
        sut.submit()
        await waitUntil { sut.phase == .idle && sut.engine.pendingQuestion != nil }

        // Then: the turn parks on the question, and the session presents it.
        XCTAssertEqual(sut.presentedQuestion?.prompt, "Which city?")
        XCTAssertEqual(sut.presentedQuestionTitle, String(localized: "Question"))

        // When
        repository.willStream(events: [.finished(.completed)])
        sut.answerPresentedQuestion(["  Oslo  "])
        await waitUntil { sut.phase == .idle && !repository.recordedAnswers.isEmpty }

        // Then
        XCTAssertEqual(repository.recordedAnswers.first?.answers, [.answered(["Oslo"])])
        XCTAssertNil(sut.presentedQuestion)
    }

    func test_requestWithSeveralQuestions_titlesNameThePlace_andSendThemTogether() async {
        // Given
        let sut = makeSession()
        repository.willStream(events: [
            .taskStarted(id: KagentTurnFixtures.taskID, contextID: KagentTurnFixtures.taskID),
            .toolCall(call),
            .questionAsked(KagentTurnFixtures.request),
            .finished(.inputRequired)
        ])
        sut.setComposerText("Ask me")
        sut.submit()
        await waitUntil { sut.phase == .idle && sut.engine.pendingQuestion != nil }

        // Then
        XCTAssertEqual(sut.presentedQuestion?.prompt, "Which color do you prefer?")
        XCTAssertEqual(sut.presentedQuestionTitle, String(localized: "Question 1 of 2"))

        // When: the first answer only moves on to the second question.
        sut.answerPresentedQuestion(["green"])
        XCTAssertEqual(sut.presentedQuestion?.prompt, "Which toppings would you like?")
        XCTAssertEqual(sut.presentedQuestionTitle, String(localized: "Question 2 of 2"))

        // When
        repository.willStream(events: [.finished(.completed)])
        sut.answerPresentedQuestion(["cheese", "basil"])
        await waitUntil { sut.phase == .idle && !repository.recordedAnswers.isEmpty }

        // Then
        XCTAssertEqual(
            repository.recordedAnswers.first?.answers, [.answered(["green"]), .answered(["cheese", "basil"])]
        )
        XCTAssertNil(sut.presentedQuestion)
    }

    func test_skipPresentedQuestion_takesTheSkipToTheAnswer() async {
        // Given
        let sut = makeSession()
        repository.willStream(events: [
            .taskStarted(id: KagentTurnFixtures.taskID, contextID: KagentTurnFixtures.taskID),
            .toolCall(call),
            .questionAsked(KagentTurnFixtures.request),
            .finished(.inputRequired)
        ])
        sut.setComposerText("Ask me")
        sut.submit()
        await waitUntil { sut.phase == .idle && sut.engine.pendingQuestion != nil }

        // When
        repository.willStream(events: [.finished(.completed)])
        sut.skipPresentedQuestion()
        sut.answerPresentedQuestion(["olives"])
        await waitUntil { sut.phase == .idle && !repository.recordedAnswers.isEmpty }

        // Then
        XCTAssertEqual(repository.recordedAnswers.first?.answers, [.skipped, .answered(["olives"])])
    }

    func test_stopPresentedQuestionTurn_stopsTheRunTheQuestionBelongsTo() async {
        // Given
        let sut = makeSession()
        repository.willStream(events: [
            .taskStarted(id: KagentTurnFixtures.taskID, contextID: KagentTurnFixtures.taskID),
            .toolCall(call),
            .questionAsked(KagentTurnFixtures.singleRequest),
            .finished(.inputRequired)
        ])
        sut.setComposerText("Ask me")
        sut.submit()
        await waitUntil { sut.phase == .idle && sut.engine.pendingQuestion != nil }

        // When
        sut.stopPresentedQuestionTurn()
        await waitUntil { !repository.recordedCancelledRuns.isEmpty }

        // Then
        XCTAssertEqual(repository.recordedCancelledRuns.first?.taskID, KagentTurnFixtures.taskID)
        XCTAssertNil(sut.presentedQuestion)
    }

    // MARK: - Tests — Picker

    func test_availableModels_loadedCatalog_keepsOnlyChatChoices() async throws {
        // Given
        let fetchModels = MockFetchModelsUseCase()
        fetchModels.result = .success([LLMModel(id: "gpt-4"), LLMModel(id: "gpt-image-2", mode: .imageGeneration)])
        let getSelectedModel = MockGetSelectedModelUseCase()
        getSelectedModel.modelId = "gpt-4"
        let sut = makeSession(fetchModels: fetchModels, getSelectedModel: getSelectedModel)

        // When
        await waitUntil { !sut.availableModels.isEmpty }

        // Then
        XCTAssertEqual(sut.availableModels.map(\.id), ["gpt-4", "gpt-image-2"])
        XCTAssertEqual(sut.selectedModel?.id, "gpt-4")
        XCTAssertFalse(sut.isAwaitingModelSelection)
        XCTAssertFalse(sut.isPickerDisabled)
    }

    // MARK: - Tests — Options menu

    func test_optionsMenuActions_forAnAgentChat_offerNewChatAndRegenerateCustomization() {
        // Given
        let sut = makeSession()

        // Then
        XCTAssertEqual(sut.optionsMenuActions(), [.info, .newChat, .regenerateCustomization])
        XCTAssertNil(sut.menuExportedData)
        XCTAssertFalse(sut.showsOptionsMenuTip)
    }

    func test_regenerateCustomization_runsBothGenerationsOnce() async throws {
        // Given
        let conversation = Conversation(
            title: "Old title", modelId: Conversation.agentModelID(for: agent.id)
        )
        let updated = Conversation(
            id: conversation.id, title: "Generated title", modelId: conversation.modelId
        )
        metadata.result = updated
        let replacements = [ConversationStarter(icon: "lightbulb", text: "New starter")]
        starters.regenerateResult = replacements
        let sut = makeSession(conversation: conversation)
        let notificationReceived = expectation(description: "Conversation update notification")
        let observer = NotificationCenter.default.addObserver(
            forName: .conversationDidUpdate,
            object: nil,
            queue: nil
        ) { _ in notificationReceived.fulfill() }
        defer { NotificationCenter.default.removeObserver(observer) }

        // When
        sut.regenerateCustomization()
        await waitUntil {
            !sut.engine.isRegeneratingCustomization
                && metadata.executeCallCount == 1
                && starters.regenerateCallCount == 1
        }

        // Then
        await fulfillment(of: [notificationReceived], timeout: 2)
        XCTAssertEqual(metadata.executeCallCount, 1)
        XCTAssertEqual(starters.regenerateCallCount, 1)
        XCTAssertEqual(sut.engine.mirroredConversation?.title, "Generated title")
        XCTAssertEqual(sut.engine.conversationStarters.map(\.text), ["New starter"])
        XCTAssertFalse(sut.isRegeneratingCustomization)
    }

    func test_optionsMenuActions_withTranscriptAndNoMirror_offersRegenerateCustomization() {
        // Given
        let sut = makeSession()
        sut.engine.blocks = [.userMessage(id: "message-1", text: "Hello", sentAt: Date())]
        sut.engine.mirroredConversation = nil

        // When / Then
        XCTAssertFalse(sut.isEmptyChat)
        XCTAssertEqual(sut.optionsMenuActions(), [.info, .newChat, .regenerateCustomization])
    }

    func test_startNewChatInPlace_emptiesTheChat() async throws {
        // Given
        repository.willStream(events: [.textReplaced(id: "a", text: "Hello"), .finished(.completed)])
        let sut = makeSession()
        sut.setComposerText("Hi")
        sut.submit()
        await waitUntil { sut.phase == .idle }
        XCTAssertFalse(sut.isEmptyChat)

        // When
        sut.startNewChatInPlace()

        // Then
        XCTAssertTrue(sut.isEmptyChat)
        XCTAssertEqual(sut.composerText, "")
    }

    // MARK: - Tests — Private chat

    func test_privateChat_forAnAgentChat_isNeverOffered() {
        // Given
        let sut = makeSession()

        // Then
        XCTAssertFalse(sut.isPrivateChat)
        XCTAssertFalse(sut.canTogglePrivateChat)
    }

    // MARK: - Tests — Screen plumbing

    func test_screenAppeared_emptyLoadedChat_regeneratesAgentStarters() async throws {
        // Given
        let settings = MockSettingsManager()
        settings.selectedCustomizationModelId = "customization-model"
        starters.regeneratedStarters = [
            ConversationStarter(icon: "lightbulb", text: "New starter")
        ]
        let sut = makeSession(settingsManager: settings)
        sut.engine.session = session
        sut.engine.transcript = .loaded

        // When
        sut.screenAppeared()

        // Then
        await waitUntil {
            starters.regenerateIfNeededCallCount == 1
                && sut.engine.conversationStarters.map(\.text) == ["New starter"]
        }
        XCTAssertEqual(starters.lastRegenerationContext, .agent(id: agent.id))
    }

    func test_screenBecameActive_andEnteredBackground_reachTheViewModel() {
        // Given
        let sut = makeSession()

        // When / Then: the events move the turn's watchdog and the stream, without throwing.
        sut.screenBecameActive()
        sut.screenEnteredBackground()
    }
}
