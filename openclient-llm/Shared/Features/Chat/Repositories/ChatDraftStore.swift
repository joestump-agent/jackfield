//
//  ChatDraftStore.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 29/11/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

nonisolated struct ChatDraftStore: Sendable {
    typealias Snapshot = [UUID: ChatDraftRecord]

    struct Removal: Codable, Equatable, Sendable {
        let matchingRevisions: [UUID: Date]
        let deletedParents: [UUID: Date]
        let purgeThrough: Date?
        let reset: Bool
    }

    private struct State: Codable, Equatable, Sendable {
        var records: Snapshot = [:]
        var deletedParents: [UUID: Date] = [:]
        var purgeThrough: Date?
        var resetAt: Date?
    }

    private struct StoredParentRevision: Decodable, Sendable {
        let id: UUID
        let updatedAt: Date
    }

    static let shared = ChatDraftStore(baseDirectory: AppDataLocation.documentsURL)
    /// The key under which a change's notification names who made it, so that they can ignore it.
    static let originKey = "origin"
    static let fileLock = NSLock()
    /// Runs what the main actor asks for, in that order, so a chat opened right after another was left finds the text
    /// that one saved.
    private static let backgroundQueue: DispatchQueue = {
        let queue = DispatchQueue(label: "openclient.chat-drafts", qos: .userInitiated)
        #if os(iOS)
        let willTerminate = UIApplication.willTerminateNotification
        #else
        let willTerminate = NSApplication.willTerminateNotification
        #endif
        _ = NotificationCenter.default.addObserver(forName: willTerminate, object: nil, queue: nil) { _ in
            queue.sync {}
        }
        return queue
    }()
    private let fileURL: URL
    private let notificationCenter: NotificationCenter

    init(baseDirectory: URL, notificationCenter: NotificationCenter = .default) {
        fileURL = baseDirectory.appendingPathComponent("ChatDrafts.json")
        self.notificationCenter = notificationCenter
    }

    func record(for conversationId: UUID) throws -> ChatDraftRecord? {
        try snapshot()[conversationId]
    }

    func save(text: String, for conversationId: UUID, parentRevision: Date = .distantPast) throws {
        if try write(text: text, for: conversationId, parentRevision: parentRevision) {
            postChange(of: conversationId)
        }
    }

    /// Saves without file access on the caller's thread. The text is written even if the caller goes away.
    @MainActor
    func saveInBackground(
        text: String,
        for conversationId: UUID,
        parentRevision: Date,
        continuesSavedText: Bool,
        origin: UUID,
        completion: @escaping @MainActor @Sendable (Error?) -> Void
    ) {
        Self.backgroundQueue.async {
            let result = Result {
                let saved = continuesSavedText ? try record(for: conversationId)?.text ?? "" : ""
                return try write(text: saved + text, for: conversationId, parentRevision: parentRevision)
            }
            // Observers on the main queue would hold up this one, and quitting waits for it on the main thread.
            DispatchQueue.main.async {
                switch result {
                case .success(let didWrite):
                    if didWrite { postChange(of: conversationId, origin: origin) }
                    completion(nil)
                case .failure(let error):
                    completion(error)
                }
            }
        }
    }

    /// Reads without file access on the caller's thread, after every save asked for before.
    func recordInBackground(for conversationId: UUID) async throws -> ChatDraftRecord? {
        try await withCheckedThrowingContinuation { continuation in
            Self.backgroundQueue.async {
                continuation.resume(with: Result { try record(for: conversationId) })
            }
        }
    }

    /// Returns when every save asked for before is on disk.
    static func finishBackgroundSaves() {
        backgroundQueue.sync {}
    }

    /// Keeps the app from being suspended before every save asked for so far is on disk.
    static func holdSuspensionUntilSaved() {
        #if os(iOS)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Save drafts") { isExpired in
            if !isExpired { finishBackgroundSaves() }
        }
        #endif
    }

    private func postChange(of conversationId: UUID, origin: UUID? = nil) {
        let userInfo = origin.map { [Self.originKey: $0] }
        for name in [Notification.Name.chatDraftDidChangeLocally, .chatDraftsDidChange] {
            notificationCenter.post(name: name, object: conversationId, userInfo: userInfo)
        }
    }

    private func write(text: String, for conversationId: UUID, parentRevision: Date) throws -> Bool {
        try updateState { state in
            if let deletedAt = state.deletedParents[conversationId], parentRevision <= deletedAt { return }
            if let purgeThrough = state.purgeThrough, parentRevision <= purgeThrough { return }
            if let resetAt = state.resetAt, parentRevision <= resetAt {
                guard try isRestoredParent(conversationId, revision: parentRevision, resetAt: resetAt) else { return }
            }
            let previous = state.records[conversationId]
            // An explicit clear must supersede drafts not yet downloaded to this device.
            guard text.isEmpty || previous?.text != text else { return }
            // Keep local edits newer even if the previous revision came from a clock ahead of ours.
            let base = max(parentRevision, previous?.updatedAt ?? .distantPast)
            let date = max(Date(), base.addingTimeInterval(0.001))
            let revision = try SyncJSONCoding.makeDecoder().decode(
                Date.self, from: SyncJSONCoding.makeEncoder().encode(date)
            )
            state.records[conversationId] = ChatDraftRecord(
                conversationId: conversationId, text: text, updatedAt: revision
            )
        }
    }

    func snapshot() throws -> Snapshot {
        try Self.fileLock.withLock { try read().records }
    }

    func latestDeletionBarrier() throws -> Date? {
        try Self.fileLock.withLock {
            let state = try read()
            return [state.deletedParents.values.max(), state.purgeThrough, state.resetAt].compactMap { $0 }.max()
        }
    }

    func pendingRemoval(
        matching records: Snapshot,
        deletedParents: [UUID: Date],
        purgeThrough: Date?
    ) throws -> Removal? {
        guard !records.isEmpty || !deletedParents.isEmpty || purgeThrough != nil else { return nil }
        return try Self.fileLock.withLock {
            let state = try read()
            let parents = deletedParents.filter { id, date in state.deletedParents[id].map { date > $0 } ?? true }
            let purge: Date? = purgeThrough.flatMap { date in
                (state.purgeThrough.map { date > $0 } ?? true) ? date : nil
            }
            guard !records.isEmpty || !parents.isEmpty || purge != nil else { return nil }
            return Removal(matchingRevisions: records.mapValues(\.updatedAt), deletedParents: parents,
                           purgeThrough: purge, reset: false)
        }
    }

    /// A stale reconciliation must restart from a fresh snapshot, even when its proposed output is unchanged.
    func replace(_ records: Snapshot, ifUnchangedFrom expected: Snapshot) throws -> Bool {
        try Self.fileLock.withLock {
            var state = try read()
            guard state.records == expected else { return false }
            guard records.allSatisfy({ $0.key == $0.value.conversationId }) else {
                throw CloudSyncError.invalidConversationData
            }
            if records != expected {
                state.records = records
                try write(state)
            }
            return true
        }
    }

    func apply(_ removal: Removal) throws {
        try updateState { state in
            if let date = removal.purgeThrough {
                if removal.reset {
                    if state.resetAt.map({ date > $0 }) ?? true {
                        state.records.removeAll()
                        state.deletedParents = state.deletedParents.filter { $0.value > date }
                        state.resetAt = date
                    }
                } else {
                    state.records = state.records.filter { $0.value.updatedAt > date }
                    state.purgeThrough = max(date, state.purgeThrough ?? .distantPast)
                }
            }
            for (id, date) in removal.deletedParents {
                guard state.deletedParents[id].map({ date > $0 }) ?? true else { continue }
                state.records[id] = nil
                state.deletedParents[id] = date
            }
            for (id, revision) in removal.matchingRevisions where state.records[id]?.updatedAt == revision {
                state.records[id] = nil
            }
        }
    }

    func rollback(staged: Snapshot, to original: Snapshot) throws {
        try update { records in
            // Synchronization stages upserts only; physical removal follows a committed deletion.
            for (id, stagedRecord) in staged where stagedRecord != original[id] && records[id] == stagedRecord {
                records[id] = original[id]
            }
        }
    }

    // MARK: - Private

    // A local reset does not delete the cloud parent. Its original revision can legitimately reappear.
    private func isRestoredParent(_ id: UUID, revision: Date, resetAt: Date) throws -> Bool {
        let url = fileURL.deletingLastPathComponent()
            .appendingPathComponent("Conversations", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).json")
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return false
        }
        let parent = try SyncJSONCoding.makeDecoder().decode(StoredParentRevision.self, from: data)
        guard parent.id == id else { throw CloudSyncError.invalidConversationData }
        return parent.updatedAt <= resetAt && revision <= parent.updatedAt
    }

    @discardableResult
    private func update(_ mutation: (inout Snapshot) throws -> Void) throws -> Bool {
        try updateState { try mutation(&$0.records) }
    }

    @discardableResult
    private func updateState(_ mutation: (inout State) throws -> Void) throws -> Bool {
        try Self.fileLock.withLock {
            let original = try read()
            var updated = original
            try mutation(&updated)
            guard updated != original else { return false }
            try write(updated)
            return true
        }
    }

    private func read() throws -> State {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return State()
        }
        let state = try JSONDecoder().decode(State.self, from: data)
        guard state.records.allSatisfy({ $0.key == $0.value.conversationId }) else {
            throw CloudSyncError.invalidConversationData
        }
        return state
    }

    private func write(_ state: State) throws {
        if state == State() {
            try FileManager.default.removeItem(at: fileURL)
            return
        }
        // Preserve the exact Date read from the cloud: rounding it here would invalidate the next compare-and-swap.
        let data = try JSONEncoder().encode(state)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        #if os(iOS)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: fileURL, options: .atomic)
        #endif
        guard try Data(contentsOf: fileURL) == data else { throw CloudSyncError.invalidConversationData }
    }
}
