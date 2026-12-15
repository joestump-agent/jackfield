//
//  ScheduledTaskScheduler.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - ConversationVisibilityTracker

/// Counts how many on-screen chat views show each conversation, so a scheduled run can tell
/// whether its result would be seen without a notification.
@MainActor
final class ConversationVisibilityTracker {
    static let shared = ConversationVisibilityTracker()

    private(set) var visibleConversationIDs: Set<UUID> = []
    private var counts: [UUID: Int] = [:]

    func markVisible(_ conversationID: UUID) {
        counts[conversationID, default: 0] += 1
        visibleConversationIDs.insert(conversationID)
    }

    func markHidden(_ conversationID: UUID) {
        guard let count = counts[conversationID] else { return }
        if count > 1 {
            counts[conversationID] = count - 1
        } else {
            counts[conversationID] = nil
            visibleConversationIDs.remove(conversationID)
        }
    }

    func isVisible(_ conversationID: UUID) -> Bool {
        visibleConversationIDs.contains(conversationID)
    }
}

// MARK: - ScheduledTaskCancelling

@MainActor
protocol ScheduledTaskCancelling {
    func cancelRun(taskID: UUID)
}

// MARK: - ScheduledTaskScheduler

/// In-app timer for scheduled agent tasks.
///
/// While the app is on screen it checks the schedule store on a fixed tick. Each due task runs
/// one agent turn through its own `ChatViewModel`, so a run keeps the same catalog, tool, and
/// persistence pipeline as a typed message. A recurring task that missed deadlines fires once
/// and then resumes on its grid. When the run finishes in a chat the user is not looking at,
/// the result is posted as a local notification.
@MainActor
final class ScheduledTaskScheduler: ScheduledTaskCancelling {
    static let shared = ScheduledTaskScheduler()

    nonisolated static let defaultTickInterval: Duration = .seconds(15)
    nonisolated static let notificationBodyLength = 240

    private let store: ScheduledTaskStore
    private let loadConversationsUseCase: LoadConversationsUseCaseProtocol
    private let notificationManager: LocalNotificationManagerProtocol
    private let visibilityTracker: ConversationVisibilityTracker
    private let tickInterval: Duration
    private let now: @Sendable () -> Date
    private let makeChatViewModel: @MainActor @Sendable (Conversation?) -> ChatViewModel
    private var runningTaskIDs: Set<UUID> = []
    private var runningViewModels: [UUID: ChatViewModel] = [:]

    init(
        store: ScheduledTaskStore = .shared,
        loadConversationsUseCase: LoadConversationsUseCaseProtocol = LoadConversationsUseCase(),
        notificationManager: LocalNotificationManagerProtocol = LocalNotificationManager(),
        visibilityTracker: ConversationVisibilityTracker = .shared,
        tickInterval: Duration = ScheduledTaskScheduler.defaultTickInterval,
        now: @escaping @Sendable () -> Date = { Date() },
        makeChatViewModel: @escaping @MainActor @Sendable (Conversation?) -> ChatViewModel = {
            ChatViewModel(conversation: $0)
        }
    ) {
        self.store = store
        self.loadConversationsUseCase = loadConversationsUseCase
        self.notificationManager = notificationManager
        self.visibilityTracker = visibilityTracker
        self.tickInterval = tickInterval
        self.now = now
        self.makeChatViewModel = makeChatViewModel
    }

    /// Runs until the caller's task is cancelled, as when the app leaves the foreground.
    func run() async {
        while !Task.isCancelled {
            await startDueTasks()
            do {
                try await Task.sleep(for: tickInterval)
            } catch {
                return
            }
        }
    }

    var runningTaskIDSet: Set<UUID> { runningTaskIDs }

    /// Starts every due task that is not already running.
    func startDueTasks() async {
        guard let tasks = try? await store.tasks() else { return }
        let date = now()
        for task in tasks where task.isDue(at: date) {
            guard !runningTaskIDs.contains(task.id) else { continue }
            runningTaskIDs.insert(task.id)
            Task { await self.run(task, fireDate: date) }
        }
    }

    func cancelRun(taskID: UUID) {
        runningTaskIDs.remove(taskID)
        runningViewModels.removeValue(forKey: taskID)?.send(.stopStreamingTapped)
    }

    // MARK: - Private

    private func run(_ task: ScheduledTask, fireDate: Date) async {
        defer { runningTaskIDs.remove(task.id) }
        var conversation: Conversation?
        if let conversationID = task.conversationID,
           let conversations = try? await loadConversationsUseCase.executeLocally() {
            conversation = conversations.first { $0.id == conversationID }
        }
        guard runningTaskIDs.contains(task.id) else { return }
        let viewModel = makeChatViewModel(conversation)
        runningViewModels[task.id] = viewModel
        defer { runningViewModels[task.id] = nil }
        viewModel.send(.viewAppeared)
        await viewModel.loadTask?.value
        guard case .loaded(let loadedState) = viewModel.state, loadedState.selectedModel != nil else {
            LogManager.warning("Scheduled task \(task.id) skipped: no chat model is available.")
            await recordRun(of: task, conversationID: nil)
            return
        }
        viewModel.updateInput(task.prompt)
        viewModel.sendMessage()
        if let streamTask = viewModel.streamTask {
            await streamTask.value
        }
        // Record the run whatever its outcome, or a recurring task stays due and reruns every tick.
        guard case .loaded(let finalState) = viewModel.state else {
            await recordRun(of: task, conversationID: nil)
            return
        }
        let result = Self.result(from: finalState)
        await recordRun(of: task, conversationID: finalState.conversation?.id)
        // A run cancelled by cron_delete ends quietly: the user removed the task.
        guard runningTaskIDs.contains(task.id),
              let conversationID = finalState.conversation?.id,
              !visibilityTracker.isVisible(conversationID) else {
            return
        }
        notificationManager.sendScheduledTaskNotification(
            title: Self.title(for: finalState.conversation?.title, failed: result.failure),
            body: result.text,
            conversationID: conversationID
        )
    }

    private func recordRun(of task: ScheduledTask, conversationID: UUID?) async {
        // The task may have been deleted, or its prompt edited, while it ran.
        guard var current = try? await store.task(id: task.id) else { return }
        current.lastRunDate = now()
        if let conversationID, task.conversationID != conversationID {
            current.conversationID = conversationID
        }
        try? await store.save(current)
    }

    private static func title(for conversationTitle: String?, failed: Bool) -> String {
        let prefix = failed
            ? String(localized: "Scheduled task failed")
            : String(localized: "Scheduled task finished")
        guard let conversationTitle, !conversationTitle.isEmpty else { return prefix }
        return "\(prefix): \(conversationTitle)"
    }

    private static func result(from state: ChatViewModel.LoadedState) -> (text: String, failure: Bool) {
        if let message = state.errorMessage, !message.isEmpty {
            return (message, true)
        }
        let content = state.messages.last(where: { $0.role == .assistant && !$0.content.isEmpty })?.content ?? ""
        let preview = CronToolFormatting.preview(content, limit: notificationBodyLength)
        return (preview.isEmpty ? String(localized: "Open the chat to see the result.") : preview, false)
    }
}
