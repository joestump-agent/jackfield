//
//  KagentChatViewModel+History.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension KagentChatViewModel {
    // MARK: - Types

    enum HistoryState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    var hasHistory: Bool {
        !historySessions.isEmpty
    }

    // MARK: - Order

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

    // MARK: - Input

    /// Lists the signed-in user's sessions with this agent for the History sheet.
    func loadHistory() {
        historyTask?.cancel()
        historyState = .loading
        let repository = repository
        let a2aRepository = a2aRepository
        let agentID = agent.id
        historyTask = Task { [weak self] in
            do {
                let sessions: [KagentSessionSummary]
                if let a2aRepository {
                    // An agent's sessions are its A2A contexts: every task of the agent, grouped
                    // by context, and each group is one session.
                    let chats = try await A2AChatListUseCase(repository: a2aRepository).execute()
                    sessions = chats.map { chat in
                        KagentSessionSummary(
                            id: chat.contextID, agentID: agentID, name: chat.suggestedTitle,
                            state: .ready, updatedAt: chat.newestTimestamp, failureMessage: nil
                        )
                    }
                } else {
                    sessions = try await repository.listSessions(agentID: agentID)
                }
                guard let self else { return }
                self.historySessions = KagentChatViewModel.newestFirst(sessions)
                self.historyState = .loaded
            } catch {
                // A listing another one replaced was cancelled, which is not a failure to show.
                guard let self, !Task.isCancelled else { return }
                let failure = (error as? KagentError) ?? (error as? A2AError).map { KagentError($0) } ?? .unknown
                self.historyState = .failed(failure.localizedDescription)
            }
        }
    }
}
