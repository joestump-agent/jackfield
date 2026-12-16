//
//  FetchSkillsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated struct SkillDiscoveryResult: Sendable {
    let skills: [SkillInfo]
    let errorMessage: String?

    init(skills: [SkillInfo], errorMessage: String? = nil) {
        self.skills = skills
        self.errorMessage = errorMessage
    }
}

protocol FetchSkillsUseCaseProtocol: Sendable {
    func execute() async -> SkillDiscoveryResult
    func uploadSkill(displayTitle: String?, file: MultipartFileData) async throws -> SkillInfo
    func deleteSkill(skillId: String) async throws
    func fetchSkillHubSkills(_ query: SkillHubQuery) async throws -> SkillHubListResponse
    func fetchSkillHubSkill(name: String) async throws -> SkillHubSkill
    func fetchSkillHubSkillContent(name: String) async throws -> String
    /// Copies a Skill Hub skill into the server's skills store, where chats can use it.
    func installSkillHubSkill(name: String) async throws -> SkillInfo
}

/// Why a Skill Hub skill could not be installed, in words for the person installing it.
nonisolated enum SkillHubInstallError: LocalizedError, Equatable {
    case noStoredArchive
    case unreadableArchive

    var errorDescription: String? {
        switch self {
        case .noStoredArchive:
            String(localized: "The server has no stored files for this skill, so it cannot be installed.")
        case .unreadableArchive:
            String(localized: "The files for this skill could not be read, so it was not installed.")
        }
    }
}

struct FetchSkillsUseCase: FetchSkillsUseCaseProtocol {
    // MARK: - Properties

    static let pageSize = 100
    static let maximumPages = 10

    private let repository: SkillsRepositoryProtocol?
    private let settingsManager: SettingsManagerProtocol

    // MARK: - Init

    init(
        repository: SkillsRepositoryProtocol? = nil,
        settingsManager: SettingsManagerProtocol = SettingsManager()
    ) {
        self.repository = repository
        self.settingsManager = settingsManager
    }

    // MARK: - Execute

    func execute() async -> SkillDiscoveryResult {
        let empty = SkillDiscoveryResult(skills: [])
        let serverBaseURL = settingsManager.getServerBaseURL()
        let apiKey = settingsManager.getAPIKey()
        let customHeaders = settingsManager.getCustomHeaders()
        guard !serverBaseURL.isEmpty else { return empty }
        let repository = repository ?? SkillsRepository(apiClient: APIClient(
            serverBaseURL: serverBaseURL,
            apiKey: apiKey,
            customHeaders: customHeaders
        ))
        do {
            var skills: [SkillInfo] = []
            var seenIds = Set<String>()
            var afterId: String?
            for _ in 0..<Self.maximumPages {
                let response = try await repository.fetchSkills(
                    limit: Self.pageSize, afterId: afterId, beforeId: nil
                )
                for skill in response.data where seenIds.insert(skill.id).inserted {
                    skills.append(skill)
                }
                guard response.hasMore, let lastId = response.lastId, lastId != afterId else { break }
                afterId = lastId
                try Task.checkCancellation()
            }
            guard !Task.isCancelled,
                  isConfigurationCurrent(serverBaseURL: serverBaseURL, apiKey: apiKey) else { return empty }
            return SkillDiscoveryResult(skills: skills)
        } catch {
            guard !Task.isCancelled else { return empty }
            LogManager.debug("FetchSkillsUseCase: skills not available — \(error.localizedDescription)")
            let errorMessage = String(localized: """
                Skills could not be loaded. Check the server connection and try again.
                """)
            return SkillDiscoveryResult(skills: [], errorMessage: errorMessage)
        }
    }

    func uploadSkill(displayTitle: String?, file: MultipartFileData) async throws -> SkillInfo {
        try await resolveRepository().createSkill(displayTitle: displayTitle, file: file)
    }

    func deleteSkill(skillId: String) async throws {
        _ = try await resolveRepository().deleteSkill(skillId: skillId)
    }

    func fetchSkillHubSkills(_ query: SkillHubQuery) async throws -> SkillHubListResponse {
        try await resolveRepository().fetchSkillHubSkills(query)
    }

    func fetchSkillHubSkill(name: String) async throws -> SkillHubSkill {
        try await resolveRepository().fetchSkillHubSkill(name: name)
    }

    func fetchSkillHubSkillContent(name: String) async throws -> String {
        try await resolveRepository().fetchSkillHubSkillContent(name: name)
    }

    func installSkillHubSkill(name: String) async throws -> SkillInfo {
        // One repository for both calls, so the archive goes back to the server it came from.
        let repository = resolveRepository()
        let archive: Data
        do {
            archive = try await repository.fetchSkillHubSkillArchive(name: name)
        } catch APIError.httpError(statusCode: 404) {
            throw SkillHubInstallError.noStoredArchive
        }
        let folderName = SkillArchive.safeFolderName(name)
        let wrapped: Data
        do {
            wrapped = try SkillArchive.wrappedInFolder(archive, named: folderName)
        } catch is SkillArchive.ArchiveError {
            throw SkillHubInstallError.unreadableArchive
        }
        try Task.checkCancellation()
        let file = MultipartFileData(
            field: "files[]",
            data: wrapped,
            fileName: "\(folderName).zip",
            mimeType: "application/zip"
        )
        return try await repository.createSkill(displayTitle: name, file: file)
    }
}

private extension FetchSkillsUseCase {
    func resolveRepository() -> SkillsRepositoryProtocol {
        repository ?? SkillsRepository(apiClient: APIClient(
            serverBaseURL: settingsManager.getServerBaseURL(),
            apiKey: settingsManager.getAPIKey(),
            customHeaders: settingsManager.getCustomHeaders()
        ))
    }

    func isConfigurationCurrent(serverBaseURL: String, apiKey: String) -> Bool {
        MCPToolInfo.normalizedServerURL(settingsManager.getServerBaseURL())
            == MCPToolInfo.normalizedServerURL(serverBaseURL)
            && settingsManager.getAPIKey() == apiKey
    }
}
