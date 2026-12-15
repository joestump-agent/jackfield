//
//  ImportRepositorySkillsUseCase.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// A downloaded repository and the skill folders found in it.
nonisolated struct RepositorySkillScan: Sendable {
    let location: GitRepositoryLocation
    /// The ref the archive came from, or nil for the host's default branch.
    let ref: String?
    let archive: Data
    let skills: [RepositorySkill]
}

/// What the Skill Hub did with one uploaded skill.
nonisolated enum RepositorySkillPublishOutcome: Equatable, Sendable {
    case published(name: String)
    /// LiteLLM queues skills from keys that are not proxy admins until an admin approves them.
    case pendingReview
    /// A Skill Hub entry already has the skill's name; LiteLLM does not replace it from an upload.
    case alreadyInHub
}

/// Why a repository or one of its skills could not be imported, in words for the person importing it.
nonisolated enum RepositorySkillImportError: LocalizedError, Equatable {
    case unreadableArchive
    case repositoryTooLarge
    case skillTooLarge
    case rejected
    case notAllowed

    var errorDescription: String? {
        switch self {
        case .unreadableArchive:
            String(localized: "The repository archive could not be read.")
        case .repositoryTooLarge:
            String(localized: "The repository has more than 20,000 files or is larger than 50 MB, so it was not read.")
        case .skillTooLarge:
            String(localized: """
                This skill is larger than the Skill Hub accepts: 10 MB packed, 1,000 files, or 10 MB per file.
                """)
        case .rejected:
            String(localized: """
                The Skill Hub did not accept this skill. Its SKILL.md needs a lowercase name with hyphens and a \
                description of up to 1,024 characters.
                """)
        case .notAllowed:
            String(localized: "Your API key is not allowed to publish to the Skill Hub.")
        }
    }
}

protocol ImportRepositorySkillsUseCaseProtocol: Sendable {
    /// Downloads the repository from its host and lists the folders that hold a SKILL.md.
    func findSkills(
        in location: GitRepositoryLocation,
        ref: String?,
        accessToken: String?
    ) async throws -> RepositorySkillScan
    /// Uploads one skill folder of a scanned repository to the Skill Hub as its own entry.
    func publish(_ skill: RepositorySkill, from scan: RepositorySkillScan) async throws -> RepositorySkillPublishOutcome
}

struct ImportRepositorySkillsUseCase: ImportRepositorySkillsUseCaseProtocol {
    // MARK: - Properties

    private let archiveRepository: GitRepositoryArchiveRepositoryProtocol
    private let skillsRepository: SkillsRepositoryProtocol?
    private let settingsManager: SettingsManagerProtocol

    // MARK: - Init

    init(
        archiveRepository: GitRepositoryArchiveRepositoryProtocol = GitRepositoryArchiveRepository(),
        skillsRepository: SkillsRepositoryProtocol? = nil,
        settingsManager: SettingsManagerProtocol = SettingsManager()
    ) {
        self.archiveRepository = archiveRepository
        self.skillsRepository = skillsRepository
        self.settingsManager = settingsManager
    }

    // MARK: - Execute

    func findSkills(
        in location: GitRepositoryLocation,
        ref: String?,
        accessToken: String?
    ) async throws -> RepositorySkillScan {
        let archive = try await archiveRepository.downloadArchive(of: location, ref: ref, accessToken: accessToken)
        try Task.checkCancellation()
        let skills = try await Self.skills(in: archive.data)
        return RepositorySkillScan(location: location, ref: archive.ref, archive: archive.data, skills: skills)
    }

    func publish(
        _ skill: RepositorySkill,
        from scan: RepositorySkillScan
    ) async throws -> RepositorySkillPublishOutcome {
        let upload = try await Self.skillArchive(from: scan.archive, path: skill.path)
        try Task.checkCancellation()
        let fileName = SkillArchive.safeFolderName(skill.manifest.name ?? skill.displayName)
        let file = MultipartFileData(
            field: "file",
            data: upload,
            fileName: "\(fileName).zip",
            mimeType: "application/zip"
        )
        do {
            switch try await resolveSkillsRepository().publishSkillHubSkill(file: file) {
            case .published(let hubSkill):
                return .published(name: hubSkill.name)
            case .pendingReview:
                return .pendingReview
            }
        } catch APIError.httpError(statusCode: 409) {
            return .alreadyInHub
        } catch APIError.httpError(statusCode: 403) {
            throw RepositorySkillImportError.notAllowed
        } catch APIError.httpError(statusCode: 413) {
            throw RepositorySkillImportError.skillTooLarge
        } catch APIError.httpError(statusCode: 422) {
            throw RepositorySkillImportError.rejected
        }
    }
}

// MARK: - Private

private extension ImportRepositorySkillsUseCase {
    func resolveSkillsRepository() -> SkillsRepositoryProtocol {
        skillsRepository ?? SkillsRepository(apiClient: APIClient(
            serverBaseURL: settingsManager.getServerBaseURL(),
            apiKey: settingsManager.getAPIKey(),
            customHeaders: settingsManager.getCustomHeaders()
        ))
    }

    /// Reading a repository archive takes a moment for a large one, so it runs off the main actor.
    @concurrent
    nonisolated static func skills(in archive: Data) async throws -> [RepositorySkill] {
        do {
            return try SkillArchive.repositorySkills(in: archive)
        } catch SkillArchive.ArchiveError.tooLarge {
            throw RepositorySkillImportError.repositoryTooLarge
        } catch is SkillArchive.ArchiveError {
            throw RepositorySkillImportError.unreadableArchive
        }
    }

    @concurrent
    nonisolated static func skillArchive(from archive: Data, path: String) async throws -> Data {
        do {
            return try SkillArchive.skillArchive(fromRepositoryArchive: archive, path: path)
        } catch SkillArchive.ArchiveError.tooLarge {
            throw RepositorySkillImportError.skillTooLarge
        } catch is SkillArchive.ArchiveError {
            throw RepositorySkillImportError.unreadableArchive
        }
    }
}
