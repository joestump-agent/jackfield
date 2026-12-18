//
//  KagentSession.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

nonisolated enum KagentSessionState: Equatable, Sendable {
    case creating
    case ready
    case suspended
    case failed
    case deleting
    case deleted
    /// A state this build does not know, including the protocol's unspecified value.
    case unknown
}

/// A conversation the signed-in user holds with an agent, from the `SessionService` calls.
///
/// A kagent session lives on the server. It has no local `Conversation` and is never written to
/// the local store.
nonisolated struct KagentSessionSummary: Equatable, Identifiable, Sendable {
    /// The session's UUID. It is also the A2A context ID a turn is sent under.
    let id: String
    /// `namespace/name` of the agent the session runs, when the server reported one.
    let agentID: String?
    /// The title the user gave the session. Empty when unnamed; kagent stores no first message
    /// on a session, so an untitled one has no text until its A2A task history is read.
    let name: String
    let state: KagentSessionState
    let updatedAt: Date?
    /// Why the session failed, when its state is `.failed` and the server gave a reason.
    let failureMessage: String?
}
