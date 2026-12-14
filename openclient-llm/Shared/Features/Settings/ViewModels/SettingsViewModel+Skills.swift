//
//  SettingsViewModel+Skills.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension SettingsViewModel {
    func fetchSkills(replacingCurrent: Bool = false) {
        guard case .loaded(let loadedState) = state else { return }
        guard !loadedState.isLoadingSkills || replacingCurrent else { return }
        skillsDiscoveryTask?.cancel()
        skillsDiscoveryGeneration += 1
        let generation = skillsDiscoveryGeneration
        var update = loadedState
        update.isLoadingSkills = true
        update.skillsError = nil
        state = .loaded(update)
        let fetchUseCase = fetchSkillsUseCase
        skillsDiscoveryTask = Task { [weak self] in
            let result = await fetchUseCase.execute()
            guard let self else { return }
            defer {
                if skillsDiscoveryGeneration == generation { skillsDiscoveryTask = nil }
            }
            guard !Task.isCancelled, generation == skillsDiscoveryGeneration else { return }
            guard case .loaded(var currentState) = state else { return }
            currentState.availableSkills = result.skills
            currentState.skillsError = result.errorMessage
            currentState.isLoadingSkills = false
            // Re-sync from the manager so a server switch (which rotates the authorization
            // scope) drops enabled IDs saved under the previous scope before pruning.
            currentState.enabledSkillIds = Set(settingsManager.getEnabledSkillIds())
            if result.errorMessage == nil {
                let availableIds = Set(result.skills.map(\.id))
                let normalizedEnabledIds = Set(
                    currentState.enabledSkillIds.filter { availableIds.contains($0) }
                )
                if normalizedEnabledIds != currentState.enabledSkillIds {
                    currentState.enabledSkillIds = normalizedEnabledIds
                    settingsManager.setEnabledSkillIds(Array(normalizedEnabledIds))
                }
            }
            state = .loaded(currentState)
        }
    }

    func toggleSkill(skillId: String, enabled: Bool) {
        toggleSkills(skillIds: [skillId], enabled: enabled)
    }

    func toggleSkills(skillIds: [String], enabled: Bool) {
        guard case .loaded(var loadedState) = state else { return }
        let availableIds = Set(loadedState.availableSkills.map(\.id))
        let configurableIds = skillIds.filter { availableIds.contains($0) }
        guard !configurableIds.isEmpty else { return }
        if enabled {
            loadedState.enabledSkillIds.formUnion(configurableIds)
        } else {
            loadedState.enabledSkillIds.subtract(configurableIds)
        }
        settingsManager.setEnabledSkillIds(Array(loadedState.enabledSkillIds))
        state = .loaded(loadedState)
    }

    func uploadSkill(data: Data, fileName: String) {
        guard case .loaded(var loadedState) = state else { return }
        guard !loadedState.isUploadingSkill else { return }
        loadedState.isUploadingSkill = true
        loadedState.skillsError = nil
        state = .loaded(loadedState)
        let displayTitle = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        let fetchUseCase = fetchSkillsUseCase
        Task { [weak self] in
            let file = MultipartFileData(
                field: "files[]",
                data: data,
                fileName: fileName,
                mimeType: "application/zip"
            )
            do {
                _ = try await fetchUseCase.uploadSkill(displayTitle: displayTitle, file: file)
                guard let self else { return }
                guard case .loaded(var currentState) = state else { return }
                currentState.isUploadingSkill = false
                state = .loaded(currentState)
                self.fetchSkills(replacingCurrent: true)
            } catch {
                guard let self else { return }
                LogManager.error("Skill upload failed: \(error)")
                guard case .loaded(var currentState) = state else { return }
                currentState.isUploadingSkill = false
                currentState.skillsError = error.localizedDescription
                state = .loaded(currentState)
            }
        }
    }

    func deleteSkill(skillId: String) {
        guard case .loaded = state else { return }
        let fetchUseCase = fetchSkillsUseCase
        Task { [weak self] in
            do {
                try await fetchUseCase.deleteSkill(skillId: skillId)
                guard let self else { return }
                guard case .loaded(var currentState) = state else { return }
                currentState.availableSkills.removeAll { $0.id == skillId }
                currentState.enabledSkillIds.remove(skillId)
                settingsManager.setEnabledSkillIds(Array(currentState.enabledSkillIds))
                state = .loaded(currentState)
                self.fetchSkills(replacingCurrent: true)
            } catch {
                guard let self else { return }
                LogManager.error("Skill delete failed: \(error)")
                guard case .loaded(var currentState) = state else { return }
                currentState.skillsError = error.localizedDescription
                state = .loaded(currentState)
            }
        }
    }

    func observeSkillSettingsChanges() {
        skillsSettingsObservationTask?.cancel()
        skillsSettingsObservationTask = Task { [weak self] in
            let notifications = NotificationCenter.default.notifications(named: .skillSettingsDidChange)
            for await _ in notifications {
                guard let self else { return }
                refreshSkillSettingsState()
            }
        }
    }

    func refreshSkillSettingsState() {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.enabledSkillIds = Set(settingsManager.getEnabledSkillIds())
        state = .loaded(loadedState)
    }

    // MARK: - Skill Hub

    static let skillHubPageSize = 50

    func fetchSkillHub(resettingOffset: Bool = false) {
        guard case .loaded(let loadedState) = state else { return }
        guard !loadedState.isLoadingHubSkills || resettingOffset else { return }
        skillHubTask?.cancel()
        skillHubGeneration += 1
        let generation = skillHubGeneration
        let query = loadedState.hubQuery
        let tag = loadedState.hubSelectedTag
        let sortBy = loadedState.hubSortBy
        let sortOrder = loadedState.hubSortOrder
        let offset = resettingOffset ? 0 : (loadedState.hubNextOffset ?? 0)
        var update = loadedState
        update.isLoadingHubSkills = true
        update.hubError = nil
        state = .loaded(update)
        let fetchUseCase = fetchSkillsUseCase
        skillHubTask = Task { [weak self] in
            do {
                let response = try await fetchUseCase.fetchSkillHubSkills(
                    query: query.isEmpty ? nil : query,
                    tag: tag,
                    securityScanPassed: nil,
                    sortBy: sortBy,
                    sortOrder: sortOrder,
                    offset: offset,
                    limit: Self.skillHubPageSize
                )
                guard let self else { return }
                guard !Task.isCancelled, generation == self.skillHubGeneration else { return }
                guard case .loaded(var currentState) = self.state else { return }
                if resettingOffset {
                    currentState.hubSkills = response.skills
                } else {
                    var seenIds = Set(currentState.hubSkills.map(\.id))
                    for skill in response.skills where seenIds.insert(skill.id).inserted {
                        currentState.hubSkills.append(skill)
                    }
                }
                currentState.hubTags = response.tags
                currentState.hubTotalCount = response.count
                currentState.hubNextOffset = response.nextOffset
                currentState.isLoadingHubSkills = false
                self.state = .loaded(currentState)
            } catch {
                guard let self else { return }
                guard !Task.isCancelled, generation == self.skillHubGeneration else { return }
                LogManager.error("Skill Hub fetch failed: \(error)")
                guard case .loaded(var currentState) = self.state else { return }
                currentState.isLoadingHubSkills = false
                currentState.hubError = error.localizedDescription
                self.state = .loaded(currentState)
            }
        }
    }

    func updateSkillHubQuery(_ query: String) {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.hubQuery = query
        state = .loaded(loadedState)
    }

    func updateSkillHubTag(_ tag: String?) {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.hubSelectedTag = loadedState.hubSelectedTag == tag ? nil : tag
        state = .loaded(loadedState)
        fetchSkillHub(resettingOffset: true)
    }

    func updateSkillHubSort(field: SkillHubSortField, order: SkillHubSortOrder) {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.hubSortBy = field
        loadedState.hubSortOrder = order
        state = .loaded(loadedState)
        fetchSkillHub(resettingOffset: true)
    }

    func loadMoreSkillHub() {
        guard case .loaded(let loadedState) = state else { return }
        guard loadedState.hubNextOffset != nil else { return }
        fetchSkillHub(resettingOffset: false)
    }

    func selectSkillHubSkill(name: String) {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.selectedHubSkill = loadedState.hubSkills.first { $0.name == name }
        loadedState.hubSkillContent = nil
        loadedState.hubContentError = nil
        loadedState.isLoadingHubSkillContent = true
        state = .loaded(loadedState)
        let fetchUseCase = fetchSkillsUseCase
        Task { [weak self] in
            do {
                async let detailTask = fetchUseCase.fetchSkillHubSkill(name: name)
                async let contentTask = fetchUseCase.fetchSkillHubSkillContent(name: name)
                let (detail, content) = try await (detailTask, contentTask)
                guard let self else { return }
                guard case .loaded(var currentState) = self.state else { return }
                guard currentState.selectedHubSkill?.name == name else { return }
                currentState.selectedHubSkill = detail
                currentState.hubSkillContent = content
                currentState.isLoadingHubSkillContent = false
                self.state = .loaded(currentState)
            } catch {
                guard let self else { return }
                LogManager.error("Skill Hub detail failed: \(error)")
                guard case .loaded(var currentState) = self.state else { return }
                guard currentState.selectedHubSkill?.name == name else { return }
                currentState.isLoadingHubSkillContent = false
                currentState.hubContentError = error.localizedDescription
                self.state = .loaded(currentState)
            }
        }
    }

    func dismissSkillHubDetail() {
        guard case .loaded(var loadedState) = state else { return }
        loadedState.selectedHubSkill = nil
        loadedState.hubSkillContent = nil
        loadedState.hubContentError = nil
        loadedState.isLoadingHubSkillContent = false
        state = .loaded(loadedState)
    }
}
