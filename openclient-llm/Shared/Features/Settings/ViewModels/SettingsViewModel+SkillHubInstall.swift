//
//  SettingsViewModel+SkillHubInstall.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension SettingsViewModel {
    func installSkillHubSkill(name: String) {
        guard case .loaded(var loadedState) = state else { return }
        guard !loadedState.installingHubSkillNames.contains(name) else { return }
        loadedState.installingHubSkillNames.insert(name)
        loadedState.hubInstallError = nil
        state = .loaded(loadedState)
        let fetchUseCase = fetchSkillsUseCase
        skillHubInstallTasks[name] = Task { [weak self] in
            let result: Result<SkillInfo, Error>
            do {
                result = .success(try await fetchUseCase.installSkillHubSkill(name: name))
            } catch {
                result = .failure(error)
            }
            // A server change cancels the install, and its result no longer belongs to this server.
            guard let self, !Task.isCancelled else { return }
            self.finishSkillHubInstall(name: name, result: result)
        }
    }

    /// Stops installs that belong to the previous server and forgets their progress.
    func cancelSkillHubInstalls(in loadedState: inout LoadedState) {
        skillHubInstallTasks.values.forEach { $0.cancel() }
        skillHubInstallTasks = [:]
        loadedState.installingHubSkillNames = []
        loadedState.hubInstallError = nil
    }

    private func finishSkillHubInstall(name: String, result: Result<SkillInfo, Error>) {
        skillHubInstallTasks[name] = nil
        guard case .loaded(var currentState) = state else { return }
        currentState.installingHubSkillNames.remove(name)
        switch result {
        case .success(let skill):
            if !currentState.availableSkills.contains(where: { $0.id == skill.id }) {
                currentState.availableSkills.append(skill)
            }
            state = .loaded(currentState)
            fetchSkills(replacingCurrent: true)
        case .failure(let error):
            LogManager.error("Skill Hub install failed: \(error)")
            currentState.hubInstallError = error.localizedDescription
            state = .loaded(currentState)
        }
    }
}

extension SettingsViewModel.LoadedState {
    /// A skill installed from the Hub carries the Hub name as its title.
    func isHubSkillInstalled(_ skill: SkillHubSkill) -> Bool {
        availableSkills.contains { $0.displayTitle == skill.name }
    }
}
