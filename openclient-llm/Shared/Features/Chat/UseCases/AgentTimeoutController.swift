//
//  AgentTimeoutController.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 14/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated private func durationSeconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
}

actor AgentTimeoutController {
    // MARK: - Properties

    /// The controller of the agent loop the current task runs in, so a tool that asks the user a
    /// question while it runs can pause the loop's time budget.
    @TaskLocal static var current: AgentTimeoutController?

    private let clock = ContinuousClock()
    private let total: Duration
    private var remaining: Duration
    private var startedAt: ContinuousClock.Instant?
    private var sleeper: Task<Void, Never>?
    private var runwaySleeper: Task<Void, Never>?
    private var onTimeout: (@Sendable () -> Void)?
    private var onRunwayWarning: (@Sendable (Duration) -> Void)?
    private var hasEmittedRunwayWarning = false
    private var generation = 0
    private var isPaused = false
    private var isCancelled = false

    // MARK: - Init

    init(timeout: Duration, onRunwayWarning: (@Sendable (Duration) -> Void)? = nil) {
        self.total = timeout
        self.remaining = timeout
        self.onRunwayWarning = onRunwayWarning
    }

    // MARK: - Control

    func start(onTimeout: @escaping @Sendable () -> Void) {
        guard !isCancelled else { return }
        self.onTimeout = onTimeout
        if !isPaused { schedule() }
    }

    func remainingTime() -> Duration {
        guard !isCancelled else { return .zero }
        guard let startedAt, !isPaused else { return remaining }
        return max(.zero, remaining - startedAt.duration(to: clock.now))
    }

    func pause() {
        guard !isCancelled, !isPaused else { return }
        updateRemainingTime()
        isPaused = true
        generation += 1
        sleeper?.cancel()
        sleeper = nil
        runwaySleeper?.cancel()
        runwaySleeper = nil
    }

    func resume() {
        guard !isCancelled, isPaused else { return }
        isPaused = false
        schedule()
    }

    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        generation += 1
        sleeper?.cancel()
        sleeper = nil
        startedAt = nil
        runwaySleeper?.cancel()
        runwaySleeper = nil
        onTimeout = nil
        onRunwayWarning = nil
    }
}

actor AgentExecutionController {
    private var task: Task<Void, Never>?
    private var isCancelled = false

    func register(_ task: Task<Void, Never>) {
        if isCancelled {
            task.cancel()
        } else {
            self.task = task
        }
    }

    func cancel() {
        isCancelled = true
        task?.cancel()
        task = nil
    }
}

private extension AgentTimeoutController {
    func schedule() {
        guard onTimeout != nil else { return }
        guard remaining > .zero else {
            expire(generation: generation)
            return
        }
        generation += 1
        let currentGeneration = generation
        let delay = remaining
        startedAt = clock.now
        sleeper?.cancel()
        sleeper = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self?.expire(generation: currentGeneration)
        }
        scheduleRunwayWarning(generation: currentGeneration)
    }

    func scheduleRunwayWarning(generation: Int) {
        guard onRunwayWarning != nil, !hasEmittedRunwayWarning, total > .zero else { return }
        let thresholdSeconds = durationSeconds(total) * 0.1
        let currentRemaining = remainingTimeValue()
        guard currentRemaining > .zero else { return }
        if durationSeconds(currentRemaining) <= thresholdSeconds {
            notifyRunwayWarning(generation: generation)
            return
        }
        let delay = Duration.seconds(durationSeconds(currentRemaining) - thresholdSeconds)
        runwaySleeper?.cancel()
        runwaySleeper = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self?.notifyRunwayWarning(generation: generation)
        }
    }

    func remainingTimeValue() -> Duration {
        guard let startedAt, !isPaused else { return remaining }
        return max(.zero, remaining - startedAt.duration(to: clock.now))
    }

    func notifyRunwayWarning(generation: Int) {
        guard !isCancelled, !isPaused, generation == self.generation,
              !hasEmittedRunwayWarning, onRunwayWarning != nil else { return }
        let currentRemaining = remainingTimeValue()
        guard currentRemaining > .zero else { return }
        hasEmittedRunwayWarning = true
        runwaySleeper = nil
        onRunwayWarning?(currentRemaining)
    }

    func updateRemainingTime() {
        guard let startedAt else { return }
        let elapsed = startedAt.duration(to: clock.now)
        remaining = max(.zero, remaining - elapsed)
        self.startedAt = nil
    }

    func expire(generation: Int) {
        guard !isCancelled, !isPaused, generation == self.generation else { return }
        remaining = .zero
        startedAt = nil
        sleeper = nil
        runwaySleeper?.cancel()
        runwaySleeper = nil
        onRunwayWarning = nil
        let action = onTimeout
        onTimeout = nil
        action?()
    }
}
