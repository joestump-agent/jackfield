//
//  ScheduledTaskSchedulerTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ScheduledTaskSchedulerTests: XCTestCase {
    private var store: ScheduledTaskStore!
    private var fileURL: URL!
    private var notifications: MockLocalNotificationManager!
    private var visibility: ConversationVisibilityTracker!
    private var loadConversations: MockLoadConversationsUseCase!
    private var agent: MockAgentStreamUseCase!
    private var saves: [MockSaveConversationUseCase] = []
    private var models: MockFetchModelsUseCase!
    private let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
    private var viewModels: [ChatViewModel] = []
    private var scheduler: ScheduledTaskScheduler!

    override func setUp() async throws {
        try await super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScheduledTaskSchedulerTests-\(UUID().uuidString).json")
        store = ScheduledTaskStore(fileURL: fileURL)
        notifications = MockLocalNotificationManager()
        visibility = ConversationVisibilityTracker()
        loadConversations = MockLoadConversationsUseCase()
        agent = MockAgentStreamUseCase()
        agent.events = [.token("Scheduled answer")]
        models = MockFetchModelsUseCase()
        models.result = .success([LLMModel(id: "test", capabilities: [.functionCalling], maxInputTokens: 16_384)])
        saves = []
        viewModels = []
        scheduler = ScheduledTaskScheduler(
            store: store,
            loadConversationsUseCase: loadConversations,
            notificationManager: notifications,
            visibilityTracker: visibility,
            now: { [clock] in clock.now },
            makeChatViewModel: { [weak self] conversation in
                guard let self else { return ChatViewModel(conversation: conversation) }
                let save = MockSaveConversationUseCase()
                saves.append(save)
                let viewModel = ChatViewModel(
                    conversation: conversation,
                    fetchModelsUseCase: self.models,
                    agentStreamUseCase: self.agent,
                    saveConversationUseCase: save,
                    fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
                    settingsManager: MockSettingsManager(),
                    getUserProfileContextUseCase: MockGetUserProfileContextUseCase(),
                    getMemoryContextUseCase: MockGetMemoryContextUseCase(),
                    streamingBackgroundUseCase: MockStreamingBackgroundUseCase(),
                    notifyStreamingCompletedUseCase: MockNotifyStreamingCompletedUseCase(),
                    compactConversationUseCase: MockCompactConversationUseCase(),
                    reminderScheduler: MockReminderScheduler()
                )
                self.viewModels.append(viewModel)
                return viewModel
            }
        )
    }

    override func tearDown() async throws {
        for viewModel in viewModels {
            viewModel.send(.stopStreamingTapped)
        }
        viewModels = []
        scheduler = nil
        try? FileManager.default.removeItem(at: fileURL)
        try await super.tearDown()
    }

    private func dueTask(_ prompt: String = "Summarize", conversationID: UUID? = nil) -> ScheduledTask {
        ScheduledTask(
            prompt: prompt,
            conversationID: conversationID,
            schedule: .oneShot(fireAt: clock.now.addingTimeInterval(-60))
        )
    }

    /// Waits for the single scheduled run to start, then for its turn and persistence to finish.
    private func finishRun() async {
        await waitUntil { self.viewModels.first?.streamTask != nil }
        await viewModels.first?.streamTask?.value
        await viewModels.first?.persistenceTask?.value
    }

    private func waitUntil(_ condition: @MainActor () async -> Bool) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Due tasks

    /// A recurring task created a while before the test clock, so its first slot has passed.
    private func everyMinuteTask() -> ScheduledTask {
        ScheduledTask(
            prompt: "Hourly", schedule: .cron(expression: "* * * * *"), createdAt: clock.now.addingTimeInterval(-120)
        )
    }

    func test_startDueTasks_futureTask_doesNotRun() async throws {
        let later = clock.now.addingTimeInterval(3_600)
        try await store.save(ScheduledTask(prompt: "Later", schedule: .oneShot(fireAt: later)))

        await scheduler.startDueTasks()

        // Checked synchronously: a started run is registered before startDueTasks returns.
        XCTAssertEqual(scheduler.runningTaskIDSet, [])
        XCTAssertTrue(viewModels.isEmpty)
    }

    func test_startDueTasks_recurringTaskNotYetDue_doesNotRun() async throws {
        try await store.save(ScheduledTask(
            prompt: "Daily", schedule: .cron(expression: "0 9 * * *"), createdAt: clock.now.addingTimeInterval(-60)
        ))

        await scheduler.startDueTasks()

        XCTAssertEqual(scheduler.runningTaskIDSet, [])
        XCTAssertTrue(viewModels.isEmpty)
    }

    func test_startDueTasks_recurringTaskAfterItsRun_waitsForTheNextSlot() async throws {
        let task = everyMinuteTask()
        try await store.save(task)
        await scheduler.startDueTasks()
        await finishRun()
        await waitUntil { (try? await self.store.task(id: task.id))?.lastRunDate != nil }
        await waitUntil { self.scheduler.runningTaskIDSet.isEmpty }

        await scheduler.startDueTasks()

        XCTAssertEqual(scheduler.runningTaskIDSet, [])
        XCTAssertEqual(viewModels.count, 1)
        clock.now = clock.now.addingTimeInterval(60)
        await scheduler.startDueTasks()
        XCTAssertEqual(scheduler.runningTaskIDSet, [task.id])
    }

    func test_startDueTasks_dueTask_sendsPromptAndPersistsTheChat() async throws {
        let task = dueTask()
        try await store.save(task)

        await scheduler.startDueTasks()
        await finishRun()

        XCTAssertEqual(self.agent.receivedMessages.last?.last { $0.role == .user }?.content, "Summarize")
        let saved = try XCTUnwrap(saves.first?.savedConversations.last)
        XCTAssertEqual(saved.messages.last?.content, "Scheduled answer")
        await waitUntil { (try? await self.store.task(id: task.id))?.lastRunDate != nil }
        let updated = try await store.task(id: task.id)
        XCTAssertNotNil(updated?.lastRunDate)
        XCTAssertNotNil(updated?.conversationID)
    }

    func test_startDueTasks_existingConversation_runsInIt() async throws {
        let conversation = Conversation(modelId: "test", messages: [ChatMessage(role: .user, content: "Earlier")])
        loadConversations.result = .success([conversation])
        try await store.save(dueTask(conversationID: conversation.id))

        await scheduler.startDueTasks()
        await finishRun()

        XCTAssertEqual(saves.first?.savedConversations.last?.id, conversation.id)
        XCTAssertEqual(saves.first?.savedConversations.last?.messages.count, 3)
    }

    func test_startDueTasks_noModelAvailable_recordsRunWithoutSending() async throws {
        models.result = .success([])
        let task = dueTask()
        try await store.save(task)

        await scheduler.startDueTasks()
        await waitUntil { (try? await self.store.task(id: task.id))?.lastRunDate != nil }

        XCTAssertEqual(agent.executeCallCount, 0)
        XCTAssertTrue(notifications.scheduledTaskNotifications.isEmpty)
    }

    // MARK: - Repeated ticks

    func test_startDueTasks_taskAlreadyRunning_isNotStartedTwice() async throws {
        agent.waitsForCancellation = true
        try await store.save(everyMinuteTask())

        await scheduler.startDueTasks()
        await scheduler.startDueTasks()

        XCTAssertEqual(viewModels.count, 1)
        XCTAssertEqual(scheduler.runningTaskIDSet.count, 1)
    }

    // MARK: - Notifications

    func test_run_conversationNotVisible_postsResultNotification() async throws {
        try await store.save(dueTask())

        await scheduler.startDueTasks()
        await waitUntil { !self.notifications.scheduledTaskNotifications.isEmpty }

        let notification = try XCTUnwrap(notifications.scheduledTaskNotifications.first)
        XCTAssertEqual(notification.body, "Scheduled answer")
        XCTAssertEqual(notification.title, String(localized: "Scheduled task finished: Summarize"))
        XCTAssertEqual(notification.conversationID, saves.first?.savedConversations.last?.id)
    }

    func test_run_conversationVisible_sendsNoNotification() async throws {
        let task = dueTask()
        let conversation = Conversation(id: UUID(), modelId: "test", messages: [])
        var bound = task
        bound.conversationID = conversation.id
        loadConversations.result = .success([conversation])
        visibility.markVisible(conversation.id)
        try await store.save(bound)

        await scheduler.startDueTasks()
        await finishRun()

        XCTAssertTrue(notifications.scheduledTaskNotifications.isEmpty)
    }

    func test_run_failedTurn_notifiesWithTheError() async throws {
        agent.events = []
        agent.error = NSError(domain: "test", code: 1)
        try await store.save(dueTask())

        await scheduler.startDueTasks()
        await waitUntil { !self.notifications.scheduledTaskNotifications.isEmpty }

        let notification = try XCTUnwrap(notifications.scheduledTaskNotifications.first)
        XCTAssertEqual(notification.title, String(localized: "Scheduled task failed: Summarize"))
        XCTAssertFalse(notification.body.isEmpty)
    }

    // MARK: - Cancellation and deletion

    func test_cancelRun_stopsTheActiveTurn() async throws {
        agent.waitsForCancellation = true
        agent.events = [.token("Partial")]
        let task = everyMinuteTask()
        try await store.save(task)
        await scheduler.startDueTasks()
        await waitUntil { self.agent.executeCallCount == 1 }

        scheduler.cancelRun(taskID: task.id)

        XCTAssertEqual(scheduler.runningTaskIDSet, [])
        await viewModels.first?.streamTask?.value
        await waitUntil { self.agent.didTerminate }
        XCTAssertTrue(agent.didTerminate)
    }

    func test_run_taskDeletedWhileRunning_doesNotResurrectIt() async throws {
        agent.waitsForCancellation = true
        agent.events = [.token("Partial")]
        let task = everyMinuteTask()
        try await store.save(task)
        await scheduler.startDueTasks()
        await waitUntil { self.agent.executeCallCount == 1 }
        _ = try await store.delete(id: task.id)
        scheduler.cancelRun(taskID: task.id)
        await viewModels.first?.streamTask?.value
        await viewModels.first?.persistenceTask?.value

        let remaining = try await store.tasks()
        XCTAssertEqual(remaining, [])
        XCTAssertTrue(notifications.scheduledTaskNotifications.isEmpty)
    }

    // MARK: - Tool availability

    func test_agentTools_privateChat_excludeCronTools() async throws {
        let cronTools: Set<String> = ["cron_create", "cron_list", "cron_delete"]

        let regular = try await toolNames(isPrivateChat: false)
        let privateChat = try await toolNames(isPrivateChat: true)

        XCTAssertTrue(cronTools.isSubset(of: regular))
        XCTAssertTrue(cronTools.isDisjoint(with: privateChat))
    }

    /// Sends one agent turn and returns the tool names it advertised.
    private func toolNames(isPrivateChat: Bool) async throws -> Set<String> {
        let agent = MockAgentStreamUseCase()
        agent.events = [.token("Answer")]
        let viewModel = ChatViewModel(
            isPrivateChat: isPrivateChat,
            fetchModelsUseCase: models,
            agentStreamUseCase: agent,
            saveConversationUseCase: MockSaveConversationUseCase(),
            fetchMCPToolsUseCase: MockFetchMCPToolsUseCase(),
            settingsManager: MockSettingsManager(),
            getUserProfileContextUseCase: MockGetUserProfileContextUseCase(),
            getMemoryContextUseCase: MockGetMemoryContextUseCase(),
            streamingBackgroundUseCase: MockStreamingBackgroundUseCase(),
            notifyStreamingCompletedUseCase: MockNotifyStreamingCompletedUseCase(),
            compactConversationUseCase: MockCompactConversationUseCase(),
            reminderScheduler: MockReminderScheduler()
        )
        viewModel.send(.viewAppeared)
        await viewModel.loadTask?.value
        viewModel.updateInput("Hello")
        viewModel.sendMessage()
        await viewModel.streamTask?.value
        XCTAssertEqual(agent.executeCallCount, 1)
        return Set(agent.receivedToolNames)
    }

    // MARK: - Visibility

    func test_visibilityTracker_multipleWindows_staysVisibleUntilAllLeave() {
        let id = UUID()

        visibility.markVisible(id)
        visibility.markVisible(id)
        visibility.markHidden(id)
        XCTAssertTrue(visibility.isVisible(id))
        visibility.markHidden(id)
        XCTAssertFalse(visibility.isVisible(id))
    }
}
