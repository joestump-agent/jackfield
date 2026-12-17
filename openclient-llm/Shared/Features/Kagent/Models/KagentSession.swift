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

/// A lifecycle operation the server is running on a session. A send needs a ready session with
/// none of these in progress, so the app names one to explain a session it cannot talk to yet.
nonisolated enum KagentSessionOperation: Equatable, Sendable {
    /// The session is being created.
    case create
    /// The session is being suspended.
    case suspend
    /// A suspended session is being resumed.
    case resume
    /// The session is being deleted.
    case delete
    /// A crashed runtime is being restored to its last durable snapshot. The session stays failed
    /// until it finishes.
    case revert
    /// The server says no lifecycle operation is running, or announced none.
    case noOperation
    /// An operation this build does not name.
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
    /// The lifecycle operation the server reported, `.noOperation` when it announced none.
    let operation: KagentSessionOperation
    let updatedAt: Date?
    /// Why the session failed, when its state is `.failed` and the server gave a reason.
    let failureMessage: String?

    init(
        id: String,
        agentID: String?,
        name: String,
        state: KagentSessionState,
        operation: KagentSessionOperation = .noOperation,
        updatedAt: Date?,
        failureMessage: String?
    ) {
        self.id = id
        self.agentID = agentID
        self.name = name
        self.state = state
        self.operation = operation
        self.updatedAt = updatedAt
        self.failureMessage = failureMessage
    }
}

// MARK: - Lifecycle display

/// What a chat says about the lifecycle of the session it holds. `text` and `symbolName` are app
/// copy; `failureReason` is the server's own text, already bounded, and is rendered as data.
nonisolated struct KagentSessionLifecycleNotice: Equatable, Sendable {
    let text: String
    let symbolName: String
    /// Why the session failed, when the server said one. Plain, bounded, never markup.
    let failureReason: String?
}

extension KagentSessionSummary {
    /// The badge a chat-list row marks this session with, `nil` when it reads as ready. A session
    /// going away outranks everything; otherwise an operation in progress explains the session
    /// better than its resting state does.
    var lifecycleBadge: String? {
        switch state {
        case .deleting, .deleted: state.displayName
        default: operation.displayName ?? state.displayName
        }
    }

    /// What the chat says when this session will not take a message: it failed, is being deleted,
    /// or is gone. `nil` for a session the chat keeps its composer for.
    var lifecycleNotice: KagentSessionLifecycleNotice? {
        if state == .failed {
            return KagentSessionLifecycleNotice(
                text: operation == .revert
                    ? String(localized: "This chat failed. The server is restoring its last snapshot.")
                    : String(localized: "This chat failed."),
                symbolName: "exclamationmark.triangle", failureReason: displayFailureMessage
            )
        }
        guard refusesMessages else { return nil }
        // A delete in progress says the same as a deleting state: the session is going away.
        return KagentSessionLifecycleNotice(
            text: state == .deleted
                ? String(localized: "This chat has been deleted.")
                : String(localized: "This chat is being deleted."),
            symbolName: "trash", failureReason: nil
        )
    }

    /// Whether this session's lifecycle refuses a message outright, so the chat does not offer one.
    /// The server needs a ready session with no operation in progress; a failed or going-away
    /// session refuses, a message will not bring a deleted one back, and a delete in progress ends
    /// the session wherever the state still reads. Creating and suspended sessions keep their
    /// composer: whether the server wakes one for a message is not settled yet, and the send path
    /// reports a refusal itself.
    var refusesMessages: Bool {
        switch state {
        case .failed, .deleting, .deleted: true
        case .creating, .ready, .suspended, .unknown: operation == .delete
        }
    }
}

extension KagentSessionState {
    /// The word a row or notice gives this state, `nil` when the session reads as usable.
    var displayName: String? {
        switch self {
        case .creating: String(localized: "Creating")
        case .ready: nil
        case .suspended: String(localized: "Suspended")
        case .failed: String(localized: "Failed")
        case .deleting: String(localized: "Deleting")
        case .deleted: String(localized: "Deleted")
        case .unknown: nil
        }
    }
}

extension KagentSessionOperation {
    /// The word for an operation in progress, `nil` when none is or this build does not name it.
    var displayName: String? {
        switch self {
        case .create: String(localized: "Creating")
        case .suspend: String(localized: "Suspending")
        case .resume: String(localized: "Resuming")
        case .delete: String(localized: "Deleting")
        case .revert: String(localized: "Restoring")
        case .noOperation, .unknown: nil
        }
    }
}

// MARK: - Failure reason

extension KagentSessionSummary {
    /// How much of a failure reason the app shows. It is text the server wrote, so it is bounded
    /// before it reaches a row.
    static let failureMessageLimit = 160

    /// The failure reason folded to one bounded line of plain text, cut with three ASCII periods
    /// when it was longer. The views render it verbatim; it is never interpreted as markup.
    var displayFailureMessage: String? {
        guard state == .failed, let failureMessage else { return nil }
        // One extra character keeps the bound discoverable, so the ellipsis is the app's own.
        let folded = MCPDisplayText.sanitize(
            failureMessage, fallback: "", maximumLength: Self.failureMessageLimit + 1
        )
        guard !folded.isEmpty else { return nil }
        guard folded.count > Self.failureMessageLimit else { return folded }
        return String(folded.prefix(Self.failureMessageLimit)) + "..."
    }
}
