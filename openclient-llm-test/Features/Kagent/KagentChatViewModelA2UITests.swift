//
//  KagentChatViewModelA2UITests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The A2UI plugin: the agent's interface messages ride an artifact's data part, fold into the
/// chat's surface store, and show as a row of their own where the part arrived.
@MainActor
/// Safety: the mocks are written by `setUp` on the main actor before any test runs and read only on
/// the main actor afterwards.
final class KagentChatViewModelA2UITests: XCTestCase, @unchecked Sendable {
    // MARK: - Properties

    private var transport: MockA2ATransport!
    private var agent: KagentAgentSummary!
    private var conversationsRepository: MockConversationRepository!

    private static let session = KagentSessionSummary(
        id: "ctx-1", agentID: "kagent/coder", name: "Coder", state: .ready, updatedAt: nil, failureMessage: nil
    )
    private let basicCatalogID = "https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json"

    // MARK: - Setup

    override func setUp() async throws {
        transport = MockA2ATransport(baseURL: URL(string: "https://kagent-a2ui.test")!)
        agent = KagentAgentSummary(
            id: "kagent/coder", namespace: "kagent", name: "coder", description: nil, modelName: nil
        )
        conversationsRepository = MockConversationRepository()
    }

    override func tearDown() async throws {
        transport = nil
        agent = nil
        conversationsRepository = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_a2uiPart_createsTheSurfaceAndShowsItsRow() async throws {
        // Given: a turn whose artifact carries A2UI messages in a data part.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: createSurfaceFrames()))
        let viewModel = makeViewModel()

        // When
        viewModel.send(.draftChanged("Show me a gallery"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !viewModel.appliedA2UIBatches.isEmpty }

        // Then: the surface is in the store and the transcript shows its row.
        XCTAssertNotNil(viewModel.surfaceStore.surface(id: "s1"))
        XCTAssertTrue(viewModel.blocks.contains { block in
            guard case .a2ui(let row) = block else { return false }
            return row.surfaceIDs == ["s1"]
        })
    }

    func test_deletingTheSurface_takesItsRowOutOfTheTranscript() async throws {
        // Given: a turn whose artifact carries A2UI messages that create surface s1.
        transport.respond(to: "SendStreamingMessage", with: .openStream(events: createSurfaceFrames()))
        let viewModel = makeViewModel()
        viewModel.send(.draftChanged("Show me a gallery"))
        viewModel.send(.sendTapped)
        await waitUntil { viewModel.phase == .idle && !viewModel.appliedA2UIBatches.isEmpty }
        XCTAssertTrue(viewModel.blocks.contains { block in
            if case .a2ui = block { return true }
            return false
        })

        // When: a batch that deletes the surface arrives.
        viewModel.applyA2UI(KagentA2UIBatch(
            id: "art-del/a2ui/0",
            messages: [Data(#"{"version": "1.0", "deleteSurface": {"surfaceId": "s1"}}"#.utf8)],
            surfaceIDs: [], deletedSurfaceIDs: ["s1"]
        ))

        // Then: the row is gone with the surface.
        XCTAssertFalse(viewModel.blocks.contains { block in
            if case .a2ui = block { return true }
            return false
        })
    }

    // MARK: - Helpers

    private func createSurfaceFrames() -> [String] {
        let task = A2AFixtures.taskID
        let taskStarted = #"{"task": {"id": "\#(task)", "contextId": "ctx-1", "status": {"state": "TASK_STATE_WORKING"}}}"#
        let artifact = #"{"artifactUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "artifact": {"artifactId": "art-a2ui", "#
            + #""name": "Gallery", "parts": [{"data": [{"version": "1.0", "createSurface": {"surfaceId": "s1", "#
            + #""catalogId": "\#(basicCatalogID)"}}], "mediaType": "application/a2ui+json", "#
            + #""metadata": {"mimeType": "application/a2ui+json"}}]}}}"#
        let completed = #"{"statusUpdate": {"taskId": "\#(task)", "contextId": "ctx-1", "#
            + #""status": {"state": "TASK_STATE_COMPLETED", "timestamp": "2025-10-28T10:30:00.000Z"}}}"#
        return [taskStarted, artifact, completed].map(A2AFixtures.result)
    }

    private func makeViewModel() -> KagentChatViewModel {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: "kagent", supportsStreaming: true
        )
        let client = A2AAPIClient(endpoint: endpoint.url, tenant: endpoint.tenant, transport: transport)
        let clock = A2ATestClock()
        let repository = A2AClientRepository(
            endpoint: endpoint, apiClient: client, pause: clock.pause(for:), now: { clock.now }
        )
        return KagentChatViewModel(
            agent: agent, session: Self.session, conversation: nil,
            a2aRepository: repository, conversationRepository: conversationsRepository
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