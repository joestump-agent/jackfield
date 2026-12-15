//
//  SkillRepositoryImportViewModel.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// Finds the skills of a Git repository and publishes the chosen ones to the Skill Hub, one entry each.
@Observable
@MainActor
final class SkillRepositoryImportViewModel {
    enum Event {
        case repositoryURLChanged(String)
        case hostKindChanged(GitHostKind)
        case refChanged(String)
        case accessTokenChanged(String)
        case findSkillsTapped
        case skillToggled(path: String)
        case selectAllTapped
        case deselectAllTapped
        case publishTapped
    }

    enum SkillStatus: Equatable {
        case publishing
        case published
        case pendingReview
        case alreadyInHub
        case failed(String)
    }

    struct State: Equatable {
        var repositoryURL: String
        /// The kind of a host other than github.com and gitlab.com.
        var hostKind: GitHostKind = .gitea
        var ref = ""
        /// Kept in memory for this screen only.
        var accessToken = ""
        var isFindingSkills = false
        var findError: String?
        /// The repository the listed skills came from, such as `github.com/owner/repository @ main`.
        var scannedRepository: String?
        var skills: [RepositorySkill] = []
        var selectedPaths: Set<String> = []
        var statuses: [String: SkillStatus] = [:]
        var isPublishing = false

        /// Whether the address names a host whose kind the app cannot tell from its name.
        var needsHostKind: Bool {
            guard let host = GitRepositoryLocation.hostName(in: repositoryURL) else { return false }
            return GitRepositoryLocation.knownKind(forHost: host) == nil
        }

        var canEditRepository: Bool { !isPublishing }

        var canFindSkills: Bool {
            !repositoryURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isFindingSkills && !isPublishing
        }

        var canPublish: Bool { !selectedPaths.isEmpty && !isFindingSkills && !isPublishing }

        var selectableSkills: [RepositorySkill] { skills.filter(\.fitsSkillHub) }
    }

    // MARK: - Properties

    private(set) var state: State
    private let useCase: ImportRepositorySkillsUseCaseProtocol
    private let onPublished: @MainActor () -> Void
    private var scan: RepositorySkillScan?
    private var findGeneration = 0
    private(set) var findTask: Task<Void, Never>?
    private(set) var publishTask: Task<Void, Never>?

    // MARK: - Init

    init(
        repositoryURL: String = "",
        useCase: ImportRepositorySkillsUseCaseProtocol = ImportRepositorySkillsUseCase(),
        onPublished: @escaping @MainActor () -> Void = {}
    ) {
        state = State(repositoryURL: repositoryURL)
        self.useCase = useCase
        self.onPublished = onPublished
    }

    isolated deinit {
        findTask?.cancel()
        publishTask?.cancel()
    }

    // MARK: - Events

    func send(_ event: Event) {
        switch event {
        case .repositoryURLChanged(let url):
            updateRepository { $0.repositoryURL = url }
        case .hostKindChanged(let kind):
            updateRepository { $0.hostKind = kind }
        case .refChanged(let ref):
            updateRepository { $0.ref = ref }
        case .accessTokenChanged(let token):
            updateRepository { $0.accessToken = token }
        case .findSkillsTapped:
            findSkills()
        case .skillToggled(let path):
            toggleSkill(path: path)
        case .selectAllTapped:
            setAllSelected(true)
        case .deselectAllTapped:
            setAllSelected(false)
        case .publishTapped:
            publishSelected()
        }
    }
}

// MARK: - Finding Skills

private extension SkillRepositoryImportViewModel {
    /// A different repository, ref, or token makes the listed skills stale, so they are cleared.
    func updateRepository(_ change: (inout State) -> Void) {
        guard state.canEditRepository else { return }
        let previous = state
        change(&state)
        guard state != previous else { return }
        findTask?.cancel()
        findGeneration += 1
        scan = nil
        state.isFindingSkills = false
        state.findError = nil
        state.scannedRepository = nil
        state.skills = []
        state.selectedPaths = []
        state.statuses = [:]
    }

    func findSkills() {
        guard state.canFindSkills else { return }
        let location: GitRepositoryLocation
        let ref: String?
        let accessToken: String?
        do {
            location = try GitRepositoryLocation(parsing: state.repositoryURL, customKind: state.hostKind)
            ref = try GitRepositoryLocation.normalizedRef(state.ref)
            accessToken = try GitRepositoryLocation.normalizedAccessToken(state.accessToken)
        } catch {
            state.findError = error.localizedDescription
            return
        }
        findTask?.cancel()
        findGeneration += 1
        let generation = findGeneration
        scan = nil
        state.isFindingSkills = true
        state.findError = nil
        state.scannedRepository = nil
        state.skills = []
        state.selectedPaths = []
        state.statuses = [:]
        let useCase = useCase
        findTask = Task { [weak self] in
            let result: Result<RepositorySkillScan, Error>
            do {
                result = .success(try await useCase.findSkills(in: location, ref: ref, accessToken: accessToken))
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled, generation == self.findGeneration else { return }
            self.finishFinding(result)
        }
    }

    func finishFinding(_ result: Result<RepositorySkillScan, Error>) {
        findTask = nil
        state.isFindingSkills = false
        switch result {
        case .success(let scan):
            self.scan = scan
            state.scannedRepository = scan.ref.map { "\(scan.location.displayName) @ \($0)" }
                ?? scan.location.displayName
            state.skills = scan.skills
            state.selectedPaths = Set(scan.skills.filter { $0.fitsSkillHub && $0.manifest.isPublishable }.map(\.path))
        case .failure(let error) where error is CancellationError:
            break
        case .failure(let error):
            LogManager.warning("Repository skill scan failed: \(error)")
            state.findError = error.localizedDescription
        }
    }

    func setAllSelected(_ isSelected: Bool) {
        guard !state.isPublishing else { return }
        state.selectedPaths = isSelected ? Set(state.selectableSkills.map(\.path)) : []
    }

    func toggleSkill(path: String) {
        guard !state.isPublishing, state.selectableSkills.contains(where: { $0.path == path }) else { return }
        if state.selectedPaths.contains(path) {
            state.selectedPaths.remove(path)
        } else {
            state.selectedPaths.insert(path)
        }
    }
}

// MARK: - Publishing

private extension SkillRepositoryImportViewModel {
    func publishSelected() {
        guard state.canPublish, let scan else { return }
        let skills = scan.skills.filter { state.selectedPaths.contains($0.path) }
        state.isPublishing = true
        for skill in skills {
            state.statuses[skill.path] = .publishing
        }
        let useCase = useCase
        publishTask = Task { [weak self] in
            var publishedAny = false
            // One at a time, so a slow server sees a single upload and each row reports as soon as it finishes.
            for skill in skills {
                let status: SkillStatus
                do {
                    status = Self.status(for: try await useCase.publish(skill, from: scan))
                    publishedAny = publishedAny || status == .published
                } catch is CancellationError {
                    return
                } catch {
                    LogManager.warning("Repository skill publish failed: \(error)")
                    status = .failed(error.localizedDescription)
                }
                guard let self, !Task.isCancelled else { return }
                self.record(status, for: skill.path)
            }
            guard let self, !Task.isCancelled else { return }
            self.publishTask = nil
            self.state.isPublishing = false
            if publishedAny { self.onPublished() }
        }
    }

    static func status(for outcome: RepositorySkillPublishOutcome) -> SkillStatus {
        switch outcome {
        case .published: .published
        case .pendingReview: .pendingReview
        case .alreadyInHub: .alreadyInHub
        }
    }

    /// A skill that reached the Skill Hub leaves the selection, so publishing again retries only the failures.
    func record(_ status: SkillStatus, for path: String) {
        state.statuses[path] = status
        if case .failed = status { return }
        state.selectedPaths.remove(path)
    }
}
