//
//  KagentSessionSection.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// A day section of an agent's chats, with the periods of the Chats history. kagent has no
/// pinned sessions, so there is no Pinned section.
struct KagentSessionSection: Equatable, Identifiable {
    // MARK: - Properties

    let period: ConversationSection.Period
    let sessions: [KagentSessionSummary]

    var id: String { period.rawValue }

    // MARK: - Factory

    /// Groups sessions already in display order, keeping that order inside each section. A
    /// session the server did not date goes under Earlier.
    static func group(
        _ sessions: [KagentSessionSummary],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [KagentSessionSection] {
        let order: [ConversationSection.Period] = [.today, .yesterday, .thisWeek, .earlier]
        let byPeriod = Dictionary(grouping: sessions) { session in
            session.updatedAt.map { ConversationSection.period(for: $0, now: now, calendar: calendar) } ?? .earlier
        }
        return order.compactMap { period in
            guard let sessions = byPeriod[period], !sessions.isEmpty else { return nil }
            return KagentSessionSection(period: period, sessions: sessions)
        }
    }
}
