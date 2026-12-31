//
//  A2AOffMainDecodingTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 31/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Synchronization
import XCTest
@testable import openclient_llm

/// An agent's task list is read, decoded, and mapped away from the main actor, where every caller
/// of it lives.
@MainActor
final class A2AOffMainDecodingTests: XCTestCase {
    // MARK: - Tests

    func test_listTasks_largeHistory_isDecodedAndMappedWhileTheMainThreadIsBusy() async throws {
        // Given: two pages. The second is only asked for once the first, a few megabytes long, has
        // been decoded and mapped, so asking for it while the main thread is blocked shows that
        // neither step needs that thread.
        let transport = MockA2ATransport()
        let text = String(repeating: "A long answer. ", count: 200_000)
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [\#(A2AFixtures.taskResult("completed", artifactText: text))], "nextPageToken": "page-2"}"#
        )))
        transport.respond(to: "ListTasks", with: .json(body: A2AFixtures.result(
            #"{"tasks": [], "nextPageToken": ""}"#
        )))
        let gate = PageGate()
        transport.onDelivery(of: "ListTasks") {
            transport.onDelivery(of: "ListTasks") { gate.secondPageAsked() }
            gate.firstPageAnswered()
        }
        let repository = makeRepository(transport)

        // When
        let listing = Task { try await repository.listTasks(A2ATaskQuery()) }
        await fulfillment(of: [gate.firstPage], timeout: 10)
        let isSecondPageAskedMeanwhile = gate.blockThisThreadUntilTheSecondPage()

        // Then
        XCTAssertTrue(isSecondPageAskedMeanwhile)
        XCTAssertEqual(gate.mainThreadAnswers, [false, false])
        let tasks = try await listing.value
        XCTAssertEqual(tasks.count, 1)
        XCTAssertGreaterThan(text.utf8.count, 2_000_000)
    }

    func test_loadTranscript_mapsTheTasksOffTheMainActor() async throws {
        // Given
        let task = KagentTurnFixtures.task(
            state: .completed, taskID: "task-1",
            artifacts: [KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("Reply")])], contextID: "context-1"
        )
        let sut = A2ATurnEngine(
            agent: A2AAgentSummary(id: "kagent/coder", namespace: "kagent", name: "coder"),
            a2aRepository: StructListingRepository(tasks: [task]),
            settingsManager: MockSettingsManager(),
            backgroundUseCase: MockStreamingBackgroundUseCase(),
            conversationRepository: MockConversationRepository()
        )
        let executor = CountingExecutor()

        // When
        let transcript = try await withTaskExecutorPreference(executor) {
            try await sut.loadA2ATranscript(contextID: "context-1")
        }

        // Then: work that stays on the main actor never reaches the task's executor.
        XCTAssertEqual(transcript.entries.count, 1)
        XCTAssertGreaterThan(executor.jobCount, 0)
    }

    func test_chatList_groupsTheTasksOffTheMainActor() async throws {
        // Given
        let task = KagentTurnFixtures.task(state: .completed, taskID: "task-1", artifacts: [], contextID: "context-1")
        let useCase = A2AChatListUseCase(repository: StructListingRepository(tasks: [task]))
        let executor = CountingExecutor()

        // When
        let chats = try await withTaskExecutorPreference(executor) { try await useCase.execute() }

        // Then
        XCTAssertEqual(chats.map(\.contextID), ["context-1"])
        XCTAssertGreaterThan(executor.jobCount, 0)
    }

    func test_timestamp_readsBothForms() {
        XCTAssertEqual(A2ATimestamp.date(from: "2023-10-27T10:00:00Z"), Date(timeIntervalSince1970: 1_698_400_800))
        XCTAssertEqual(
            A2ATimestamp.date(from: "2023-10-27T10:00:00.500Z"), Date(timeIntervalSince1970: 1_698_400_800.5)
        )
        XCTAssertNil(A2ATimestamp.date(from: "yesterday"))
    }

    // MARK: - Helpers

    private func makeRepository(_ transport: MockA2ATransport) -> A2AClientRepository {
        let endpoint = A2AAgentEndpoint(
            url: transport.baseURL.appendingPathComponent("a2a/v1"), tenant: "", supportsStreaming: false
        )
        return A2AClientRepository(
            endpoint: endpoint, apiClient: A2AAPIClient(endpoint: endpoint.url, transport: transport)
        )
    }
}

// MARK: - PageGate

/// Holds the answer to the first page until the main thread is blocked, and says whether the
/// second page was asked for before it was let go.
///
/// Safety: the semaphores and the expectation are thread-safe, and the answers are in a mutex.
nonisolated private final class PageGate: @unchecked Sendable {
    let firstPage = XCTestExpectation(description: "The first page was answered")
    private let mainIsBlocked = DispatchSemaphore(value: 0)
    private let secondPage = DispatchSemaphore(value: 0)
    private let answers = Mutex<[Bool]>([])

    /// Whether each page was answered on the main thread.
    var mainThreadAnswers: [Bool] { answers.withLock { $0 } }

    func firstPageAnswered() {
        let isMain = Thread.isMainThread
        answers.withLock { $0.append(isMain) }
        firstPage.fulfill()
        // On the main thread there is nothing to wait for: the test already failed.
        if !isMain { _ = mainIsBlocked.wait(timeout: .now() + 10) }
    }

    func secondPageAsked() {
        answers.withLock { $0.append(Thread.isMainThread) }
        secondPage.signal()
    }

    func blockThisThreadUntilTheSecondPage() -> Bool {
        mainIsBlocked.signal()
        return secondPage.wait(timeout: .now() + 10) == .success
    }
}

// MARK: - CountingExecutor

/// A task executor that counts what runs on it: the parts of a task that no actor owns.
nonisolated private final class CountingExecutor: TaskExecutor {
    private let queue = DispatchQueue(label: "A2AOffMainDecodingTests")
    private let jobs = Mutex(0)

    var jobCount: Int { jobs.withLock { $0 } }

    func enqueue(_ job: consuming ExecutorJob) {
        jobs.withLock { $0 += 1 }
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
