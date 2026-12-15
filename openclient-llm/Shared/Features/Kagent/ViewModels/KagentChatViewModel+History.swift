//
//  KagentChatViewModel+History.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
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

    // MARK: - Input

    /// Lists the signed-in user's sessions with this agent for the History sheet.
    func loadHistory() {
        historyTask?.cancel()
        historyState = .loading
        let repository = repository
        let agentID = agent.id
        historyTask = Task { [weak self] in
            do {
                let sessions = try await repository.listSessions(agentID: agentID)
                guard let self else { return }
                self.historySessions = sessions
                self.historyState = .loaded
            } catch {
                // A listing another one replaced was cancelled, which is not a failure to show.
                guard let self, !Task.isCancelled else { return }
                let failure = error as? KagentError ?? .unknown(code: .unknown)
                self.historyState = .failed(failure.localizedDescription)
            }
        }
    }
}
