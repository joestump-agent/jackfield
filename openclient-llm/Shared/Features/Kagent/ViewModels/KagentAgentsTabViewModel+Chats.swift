//
//  KagentAgentsTabViewModel+Chats.swift
//  openclient-llm
//
//  Created by Joe Stump on 18/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The chats the tab keeps and what they say about what is running. One chat belongs to one
/// kagent session, and one unsaved chat per agent waits for its first message to create one, so
/// two sessions with the same agent can run at once and each is found again by its own id.
extension KagentAgentsTabViewModel {
    // MARK: - Open chats

    /// The chat of a kagent session the tab keeps: the one it already holds, or one it opens
    /// now. An agent's chat list asks for it when a session's row opens, so leaving the chat and
    /// coming back finds the same chat, with its transcript and the turn it left streaming.
    func chat(for session: KagentSessionSummary, agent: KagentAgentSummary) -> KagentChatViewModel {
        if let held = heldChat(forSessionID: session.id) { return held }
        let chat = makeChat(agent, session)
        watchItsStream(chat)
        chats[.session(session.id)] = chat
        return chat
    }

    /// The agent's unsaved chat, which its New Chat opens: nothing has been sent there yet, and
    /// the first message that is creates the session the chat then belongs to. Opening it again
    /// before that finds the same chat.
    func newChat(for agent: KagentAgentSummary) -> KagentChatViewModel {
        let key = ChatKey.newChat(agentID: agent.id)
        if let held = chats[key] {
            // A chat kept here whose first message created its session belongs to that session
            // now: keep it there, so the next New Chat is a chat of its own and this one is not
            // lost.
            if let sessionID = held.session?.id {
                chats[key] = nil
                chats[.session(sessionID)] = held
            } else {
                return held
            }
        }
        let chat = makeChat(agent, nil)
        watchItsStream(chat)
        chats[key] = chat
        return chat
    }

    /// The chat the tab holds for a session, whichever slot it is kept under: a chat whose
    /// first message created its session is kept with the agent's unsaved chats until something
    /// asks for it by the session it now belongs to. Nothing is created here.
    private func heldChat(forSessionID sessionID: String) -> KagentChatViewModel? {
        if let held = chats[.session(sessionID)] { return held }
        guard let (key, chat) = chats.first(where: { $0.value.session?.id == sessionID }) else { return nil }
        chats[key] = nil
        chats[.session(sessionID)] = chat
        return chat
    }

    /// Keeps the tab's cap over the streams its chats open: each chat reports when a stream of
    /// its opens, and the cap closes the oldest other stream when one too many is open.
    private func watchItsStream(_ chat: KagentChatViewModel) {
        chat.streamDidBegin = { [weak self] chat in self?.enforceStreamingCap(around: chat) }
    }

    // MARK: - Streaming cap

    /// How many chats may stream at once across the app. kagent keeps a disconnected run going,
    /// so a stream the cap closes leaves its run on the server, where reopening the session
    /// attaches to it again while the chat keeps the transcript it showed.
    nonisolated static let maximumStreamingChats = 3

    /// Closes the oldest other stream when one too many is open around a stream that just
    /// opened. Only a turn whose stream is open counts: one waiting to be sent, being stopped,
    /// or parked on a question holds none, and one the cap closed stops counting until its
    /// session is opened again and the run is attached to. The streams closed first are the ones
    /// whose turns began first, so the chat in front of the user and the turns just started are
    /// the last to go.
    private func enforceStreamingCap(around newcomer: KagentChatViewModel) {
        let streaming = chats.values.filter { $0 !== newcomer && $0.phase == .streaming }
        let excess = streaming.count - Self.maximumStreamingChats + 1
        guard excess > 0 else { return }
        let oldest = streaming
            .sorted { ($0.turnBeganAt ?? .distantPast) < ($1.turnBeganAt ?? .distantPast) }
            .prefix(excess)
        // Closing the stream ends the turn here without stopping the run: the chat's background
        // task ends with it, its silence watch stops, and it keeps the rows it showed. What the
        // session is doing is the tab's answer to read until the chat is opened again, which
        // catches up with the load that attaches to the run still going.
        oldest.forEach { $0.streamClosedToStayWithinCap() }
    }

    // MARK: - Running sessions

    /// What the tab shows for one of an agent's sessions: `nil` when nothing is known to be
    /// unfinished. The chat the tab holds for that session counts first, because what it streams
    /// or parks on is known here before any read of the server can say it, so a turn started on
    /// this device shows up at once. What the chat is not telling is the server's last answer.
    func activity(agentID: String, session sessionID: String) -> KagentActiveSession? {
        if let chat = heldChat(forSessionID: sessionID), chat.agent.id == agentID {
            if chat.isTurnActive {
                let taskIDs = chat.taskID.map { [$0] } ?? []
                return KagentActiveSession(sessionID: sessionID, state: .working, taskIDs: taskIDs)
            }
            if chat.isWaitingForAnswer {
                return KagentActiveSession(sessionID: sessionID, state: .inputRequired)
            }
        }
        return activeSessions[agentID]?.first { $0.sessionID == sessionID }
    }

    /// Sessions running or waiting across every agent, which is what the Mac sidebar counts.
    var activeSessionCount: Int {
        let agentIDs = Set(activeSessions.keys).union(chats.values.map(\.agent.id))
        var count = 0
        for agentID in agentIDs {
            count += activity(agentID: agentID).count
        }
        return count
    }

    /// Every session of an agent the tab shows as running or waiting, with every chat it holds
    /// for that agent counted in.
    func activity(agentID: String) -> [KagentActiveSession] {
        var sessions = activeSessions[agentID] ?? []
        // A snapshot, so the lookups below can keep a chat under the session it belongs to
        // without changing what is being read.
        let held = Array(chats.values).filter { $0.agent.id == agentID }
        for chat in held {
            guard let sessionID = chat.session?.id else { continue }
            sessions.removeAll { $0.sessionID == sessionID }
            if let shown = activity(agentID: agentID, session: sessionID) {
                sessions.append(shown)
            }
        }
        return sessions
    }
}
