//
//  A2ATurnEngine+History.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - History

extension A2ATurnEngine {
    var hasHistory: Bool {
        !historySessions.isEmpty
    }

    /// The session updated last comes first. Sessions the server did not date follow, in its order.
    static func newestFirst(_ sessions: [KagentSessionSummary]) -> [KagentSessionSummary] {
        sessions.enumerated().sorted { lhs, rhs in
            switch (lhs.element.updatedAt, rhs.element.updatedAt) {
            case let (left?, right?) where left != right: left > right
            case (.some, nil): true
            case (nil, .some): false
            default: lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// Lists the signed-in user's sessions with this agent for the History sheet: every task the
    /// agent holds, grouped by the context it runs in, newest context first.
    func loadHistory() {
        historyTask?.cancel()
        historyState = .loading
        historyTask = Task { [weak self] in
            do {
                guard let self else { return }
                let repository = try await self.activeRepository()
                let tasks: [A2ATask]
                if let tasksRepository = repository as? any A2ARepository {
                    tasks = try await tasksRepository.listTasks(A2ATaskQuery())
                } else {
                    tasks = []
                }
                self.historySessions = Self.newestFirst(Self.sessions(from: tasks, agentID: self.agentID))
                self.historyState = .loaded
            } catch {
                // A listing another one replaced was cancelled, which is not a failure to show.
                guard let self, !Task.isCancelled else { return }
                let failure = error as? KagentError ?? .invalidResponse
                self.historyState = .failed(failure.localizedDescription)
            }
        }
    }

    /// The sessions a listing of tasks names, by the context each task runs in: one session per
    /// context, dated by its newest task status.
    static func sessions(from tasks: [A2ATask], agentID: String) -> [KagentSessionSummary] {
        var sessionsByID: [String: KagentSessionSummary] = [:]
        var order: [String] = []
        for task in tasks {
            guard !task.contextID.isEmpty else { continue }
            let updatedAt = task.status.timestamp
            if let existing = sessionsByID[task.contextID] {
                if let updatedAt, existing.updatedAt == nil || (existing.updatedAt ?? .distantPast) < updatedAt {
                    sessionsByID[task.contextID] = KagentSessionSummary(
                        id: existing.id, agentID: existing.agentID, name: existing.name, state: existing.state,
                        operation: existing.operation, updatedAt: updatedAt, failureMessage: existing.failureMessage
                    )
                }
                continue
            }
            order.append(task.contextID)
            sessionsByID[task.contextID] = KagentSessionSummary(
                id: task.contextID, agentID: agentID, name: "", state: .ready, updatedAt: updatedAt,
                failureMessage: nil
            )
        }
        return order.compactMap { sessionsByID[$0] }
    }
}

// MARK: - Sessions

/// How a chat names a new session, and how it reads a failure that ends one.
extension A2ATurnEngine {
    /// The title a new session gets from its first message: its first line, cut to 60 characters.
    /// A name may not hold a control character, so those become spaces, and the cut is trimmed
    /// again: it can end on the space between two words.
    static func sessionName(for text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var printable = String.UnicodeScalarView()
        for scalar in line.unicodeScalars {
            printable.append(CharacterSet.controlCharacters.contains(scalar) ? " " : scalar)
        }
        return String(String(printable).trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether a failure means the session is no longer the user's to read.
    static func invalidatesSession(_ error: KagentError) -> Bool {
        error == .unauthenticated
    }
}

// MARK: - Lifecycle

/// What the chat reflects of the lifecycle of the session it holds. The state arrives with the
/// session summary, from the chat list or from the history, so the chat asks nothing extra of the
/// server and the notice is whatever the listing last said.
extension A2ATurnEngine {
    /// Whether the open session refuses messages outright, so the chat withholds its composer
    /// rather than offer a send the server will reject. A chat with no session yet takes messages:
    /// its first one creates that session.
    var sessionRefusesMessages: Bool {
        session?.refusesMessages ?? false
    }

    /// The notice for a session that will not take a message, `nil` while the chat can talk to its
    /// session. Creating and suspended sessions get a chat-list badge but no chat notice: whether
    /// the server wakes one for a message is not settled yet, so their composer stays.
    var sessionLifecycleNotice: KagentSessionLifecycleNotice? {
        session?.lifecycleNotice
    }
}
