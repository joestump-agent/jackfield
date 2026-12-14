//
//  LaunchViewModel.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Modifications copyright © 2026 Joe Stump.
//

import Foundation

@Observable
@MainActor
final class LaunchViewModel {
    // MARK: - Properties

    enum Event {
        case viewAppeared
        case viewDisappeared
        case onboardingCompleted
        case resetRetried
    }

    enum State: Equatable {
        case loading
        case onboarding
        case home
        case resetFailed
    }

    private(set) var state: State
    private(set) var launchTask: Task<Void, Never>?

    private var hasStartedLaunch = false
    private var initialReset: Task<Void, Error>?
    private let checkOnboardingUseCase: CheckOnboardingUseCaseProtocol
    private let resetAppDataUseCase: ResetAppDataUseCaseProtocol
    private let attachmentMigrationUseCase: AttachmentMigrationUseCaseProtocol
    private let launchDelay: Duration

    // MARK: - Init

    init(
        state: State = .loading,
        checkOnboardingUseCase: CheckOnboardingUseCaseProtocol = CheckOnboardingUseCase(),
        resetAppDataUseCase: ResetAppDataUseCaseProtocol = ResetAppDataUseCase(),
        attachmentMigrationUseCase: AttachmentMigrationUseCaseProtocol = AttachmentMigrationUseCase(),
        launchDelay: Duration = .milliseconds(1000)
    ) {
        self.state = state
        self.checkOnboardingUseCase = checkOnboardingUseCase
        self.resetAppDataUseCase = resetAppDataUseCase
        self.attachmentMigrationUseCase = attachmentMigrationUseCase
        self.launchDelay = launchDelay
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            beginLaunch()
        case .viewDisappeared:
            endPresentation()
        case .onboardingCompleted:
            state = .home
        case .resetRetried:
            initialReset = nil
            state = .loading
            startLaunch(isOnboardingCompleted: false)
        }
    }

    // MARK: - Private functions

    private func beginLaunch() {
        guard !hasStartedLaunch else { return }
        hasStartedLaunch = true
        attachmentMigrationUseCase.execute()
        ResetAppDataUseCase.removeLegacyDeviceModelStorage()
        startLaunch(isOnboardingCompleted: checkOnboardingUseCase.execute())
    }

    private func endPresentation() {
        launchTask?.cancel()
        launchTask = nil
        if state == .loading {
            hasStartedLaunch = false
        }
    }

    private func startLaunch(isOnboardingCompleted: Bool) {
        if !isOnboardingCompleted, initialReset == nil {
            // Once cleanup starts, closing the window must not cancel it between stores.
            initialReset = Task { [resetAppDataUseCase] in try await resetAppDataUseCase.execute() }
        }
        launchTask = Task {
            do {
                if !isOnboardingCompleted { try await initialReset?.value }
            } catch {
                guard !Task.isCancelled else { return }
                LogManager.error("Initial app data reset failed")
                state = .resetFailed
                return
            }
            guard !Task.isCancelled else { return }
            await Self.waitForLaunchDelay(launchDelay)
            guard !Task.isCancelled else { return }
            state = isOnboardingCompleted ? .home : .onboarding
        }
    }

    nonisolated static func waitForLaunchDelay(_ launchDelay: Duration) async {
        guard launchDelay > .zero else { return }
        try? await Task.sleep(for: launchDelay)
    }
}
