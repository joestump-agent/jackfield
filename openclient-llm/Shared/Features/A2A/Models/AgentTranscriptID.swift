//
//  AgentTranscriptID.swift
//  openclient-llm
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - AgentTranscriptID

/// The id grammar of an agent chat's transcript rows. A2A scopes artifact ids to a task, and
/// agents commonly send `artifact-1` in every task, so a row id names its task first and then
/// the artifact or the part it shows. Every id the stream bridge and the stored reader give a
/// row is built and read here, so a task snapshot lands on the rows its stream already made and a
/// reloaded transcript keeps them. A user message keeps the A2A message id it was sent under,
/// which is what a lost turn is found by, and is not named here.
nonisolated struct AgentTranscriptID: Equatable, Sendable {
    /// What the id names inside its task.
    enum Kind: Equatable, Sendable {
        /// The reply text of an artifact.
        case reply(artifactID: String)
        /// What the agent thought before an artifact's text or tool calls.
        case thought(artifactID: String)
        /// The tool call or result of the part at `index` of an artifact.
        case tool(artifactID: String, index: Int)
        /// The A2UI batch of the part at `index` of an artifact.
        case a2ui(artifactID: String, index: Int)
        /// The note the task's status message carries.
        case status
        /// The notice that the task's turn ended.
        case end
        /// A user message the server gave no id, by its place in the task's history.
        case history(index: Int)
    }

    /// The task the row belongs to. Empty for an id no task was known for yet.
    let taskID: String
    let kind: Kind

    // MARK: - Builders

    /// The reply text of an artifact.
    static func reply(taskID: String?, artifactID: String) -> String {
        AgentTranscriptID(taskID: taskID, kind: .reply(artifactID: artifactID)).rawValue
    }

    /// The thinking of an artifact.
    static func thought(taskID: String?, artifactID: String) -> String {
        AgentTranscriptID(taskID: taskID, kind: .thought(artifactID: artifactID)).rawValue
    }

    /// The tool call or result of an artifact's part.
    static func tool(taskID: String?, artifactID: String, index: Int) -> String {
        AgentTranscriptID(taskID: taskID, kind: .tool(artifactID: artifactID, index: index)).rawValue
    }

    /// The A2UI batch of an artifact's part.
    static func a2ui(taskID: String?, artifactID: String, index: Int) -> String {
        AgentTranscriptID(taskID: taskID, kind: .a2ui(artifactID: artifactID, index: index)).rawValue
    }

    /// The id a stream's A2UI batch is shown under, scoped to the task it runs as.
    static func scoped(_ batch: A2UIBatch, to taskID: String?) -> A2UIBatch {
        A2UIBatch(
            id: scoped(batch.id, to: taskID),
            messages: batch.messages,
            surfaceIDs: batch.surfaceIDs,
            deletedSurfaceIDs: batch.deletedSurfaceIDs
        )
    }

    /// The id a stream's tool call or result is shown under, scoped to the task it runs as.
    static func scoped(_ activity: AgentToolActivity, to taskID: String?) -> AgentToolActivity {
        AgentToolActivity(
            id: scoped(activity.id, to: taskID),
            callID: activity.callID,
            name: activity.name,
            arguments: activity.arguments,
            response: activity.response,
            usage: activity.usage
        )
    }

    /// The note a task's status message carries.
    static func status(taskID: String?) -> String {
        AgentTranscriptID(taskID: taskID, kind: .status).rawValue
    }

    /// The notice that a task's turn ended.
    static func end(taskID: String?) -> String {
        AgentTranscriptID(taskID: taskID, kind: .end).rawValue
    }

    /// A user message the server gave no id.
    static func history(taskID: String?, index: Int) -> String {
        AgentTranscriptID(taskID: taskID, kind: .history(index: index)).rawValue
    }

    /// The id of the thinking of the artifact a reply or tool id names, or `nil` for an id that
    /// names none.
    static func thought(of id: String) -> String? {
        guard let parsed = AgentTranscriptID(id) ?? AgentTranscriptID(bare: id),
              let artifactID = parsed.artifactID, !artifactID.isEmpty else { return nil }
        return thought(taskID: parsed.taskID, artifactID: artifactID)
    }

    /// The id a stream event's artifact or part is shown under: scoped to the task it runs as.
    /// An id that already names that task is returned as it is, so a stream the bridge scoped and
    /// an event that reached the engine unscoped end under the same id. Without a task the id
    /// stays bare, which is what an event that arrives before any frame named the task keeps.
    static func scoped(_ id: String, to taskID: String?) -> String {
        guard let taskID, !taskID.isEmpty else { return id }
        if let parsed = AgentTranscriptID(id), parsed.taskID == taskID { return id }
        guard let bare = AgentTranscriptID(bare: id) else { return "\(taskID)/\(id)" }
        return AgentTranscriptID(taskID: taskID, kind: bare.kind).rawValue
    }

    // MARK: - Parser

    /// The id a row was given, or `nil` for one that names no task: a bare artifact or message
    /// id, or a user message's A2A id.
    init?(_ rawValue: String) {
        guard let slash = rawValue.firstIndex(of: "/") else { return nil }
        let taskID = String(rawValue[..<slash])
        guard !taskID.isEmpty,
              let kind = AgentTranscriptID.kind(of: rawValue[rawValue.index(after: slash)...]) else { return nil }
        self.taskID = taskID
        self.kind = kind
    }

    /// The id of an artifact or part no task was known for yet.
    init?(bare rawValue: String) {
        guard let kind = AgentTranscriptID.kind(of: Substring(rawValue)) else { return nil }
        taskID = ""
        self.kind = kind
    }

    private init(taskID: String?, kind: Kind) {
        self.taskID = taskID ?? ""
        self.kind = kind
    }

    /// What the part of an id after the task names. The kind is read from the end, so an artifact
    /// id may hold a slash of its own; an artifact named `status` or `end` cannot be told from
    /// the rows of those names, nor one named `history` from its first history message.
    private static func kind(of path: Substring) -> Kind? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let last = components.last else { return nil }
        if components.count == 1 { return soleKind(last) }
        if components.count == 2, components[0] == "history", let index = wholeNumber(last) {
            return .history(index: index)
        }
        if last == "thought" { return artifact(components.dropLast()).map { .thought(artifactID: $0) } }
        guard let index = wholeNumber(last) else { return .reply(artifactID: String(path)) }
        if components.count >= 3, components[components.count - 2] == "a2ui" {
            return artifact(components.dropLast(2)).map { .a2ui(artifactID: $0, index: index) }
        }
        return artifact(components.dropLast()).map { .tool(artifactID: $0, index: index) }
    }

    /// The kind of a path of one component: a task's status or end, or an artifact's reply.
    private static func soleKind(_ component: String) -> Kind? {
        switch component {
        case "status": .status
        case "end": .end
        // Alone, `thought` and `history` are the tail of a bare id, which names an artifact first.
        case "thought", "history": nil
        default: .reply(artifactID: component)
        }
    }

    /// The artifact id the components before a kind's own name, or `nil` when there is none.
    private static func artifact(_ components: ArraySlice<String>) -> String? {
        let artifactID = components.joined(separator: "/")
        return artifactID.isEmpty ? nil : artifactID
    }

    /// A part or history index, which is never negative.
    private static func wholeNumber(_ text: String) -> Int? {
        guard let number = Int(text), number >= 0 else { return nil }
        return number
    }

    var rawValue: String {
        guard !taskID.isEmpty else { return path }
        return "\(taskID)/\(path)"
    }

    private var path: String {
        switch kind {
        case .reply(let artifactID): artifactID
        case .thought(let artifactID): "\(artifactID)/thought"
        case .tool(let artifactID, let index): "\(artifactID)/\(index)"
        case .a2ui(let artifactID, let index): "\(artifactID)/a2ui/\(index)"
        case .status: "status"
        case .end: "end"
        case .history(let index): "history/\(index)"
        }
    }

    // MARK: - Parts

    /// The artifact the id names, for a reply, a thought, a tool call and an A2UI batch. A round
    /// of tool calls is grouped by it.
    var artifactID: String? {
        switch kind {
        case .reply(let artifactID), .thought(let artifactID): artifactID
        case .tool(let artifactID, _), .a2ui(let artifactID, _): artifactID
        case .status, .end, .history: nil
        }
    }
}
