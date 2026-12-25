//
//  KagentTurnFixtures.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

/// The signed-in principal an agent chat greets by. The legacy kagent transport that carried it is
/// gone, but the chat doubles still answer a current user, so the shape stays.
nonisolated struct KagentUser: Equatable, Sendable {
    var id: String?
    var label: String
}

/// Fixtures the agent-chat tests build a turn from: the parts, frames, tasks, questions and A2UI
/// messages a stream carries, as the feature models and wire types the merged client reads.
nonisolated enum KagentTurnFixtures {
    static let agentID = "kagent/coder"
    static let sessionID = "6F1A0B2C-3D4E-4F50-8161-728394A5B6C7"
    static let taskID = "task-1"
    static let messageID = "message-1"
    static let requestID = "adk-57943a37"
    static let basicCatalogID = "https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json"

    // MARK: Parts

    static func textPart(_ text: String) -> A2APart {
        .text(A2ATextPart(text: text, mediaType: "text/plain", metadata: [:]))
    }

    static func dataPart(_ data: A2AJSONValue, mimeType: String = "application/json") -> A2APart {
        .data(A2ADataPart(data: data, mediaType: mimeType, metadata: ["mimeType": .string(mimeType)]))
    }

    static func thoughtPart(_ text: String) -> A2APart {
        .text(A2ATextPart(
            text: text, mediaType: "text/plain",
            metadata: [KagentTurnEventMapper.thoughtKey: .bool(true)]
        ))
    }

    static func toolPart(type: String, name: String, callID: String = "call-1", payload: String) -> A2APart {
        var fields: [String: A2AJSONValue] = ["name": .string(name), "id": .string(callID)]
        fields[type == "function_call" ? "args" : "response"] = jsonValue(payload)
        return .data(A2ADataPart(
            data: .object(fields), mediaType: "application/json",
            metadata: [KagentTurnEventMapper.partTypeKey: .string(type)]
        ))
    }

    /// JSON text as the value a part carries, falling back to a bare string when it is not JSON.
    static func jsonValue(_ text: String) -> A2AJSONValue {
        guard let data = text.data(using: .utf8),
              let value = try? JSONDecoder().decode(A2AJSONValue.self, from: data) else { return .string(text) }
        return value
    }

    // MARK: A2UI

    static func createSurface(_ surfaceID: String) -> String {
        #"{"version": "\#(KagentTurnEventMapper.a2uiVersion)", "createSurface": {"surfaceId": "\#(surfaceID)", "catalogId": "\#(basicCatalogID)"}}"#
    }

    static func updateComponents(_ surfaceID: String, text: String = "Hello!") -> String {
        let version = KagentTurnEventMapper.a2uiVersion
        let root = #"{"id": "root", "component": "Text", "text": "\#(text)"}"#
        return #"{"version": "\#(version)", "updateComponents": {"surfaceId": "\#(surfaceID)", "components": [\#(root)]}}"#
    }

    static func a2uiPart(_ messages: [String]) -> A2APart {
        dataPart(.array(messages.map(jsonValue)), mimeType: KagentTurnEventMapper.a2uiMIMEType)
    }

    /// One A2UI message as the JSON the surface store decodes it to.
    static func a2uiJSON(_ message: String) -> Data {
        let artifact = A2AArtifact(
            artifactID: "artifact-1", name: "", description: "", parts: [a2uiPart([message])],
            metadata: [:], extensions: []
        )
        return KagentTurnEventMapper.a2uiBatches(in: artifact).first?.messages.first ?? Data()
    }

    // MARK: Questions

    static let twoQuestions =
        ##"[{"question": "Which color do you prefer?", "choices": ["red", "green", "blue"], "multiple": false}, "##
        + ##"{"question": "Which toppings would you like?", "choices": ["cheese", "olives", "basil"], "multiple": true}]"##

    static let request = KagentQuestionRequest(id: requestID, taskID: taskID, questions: [
        KagentQuestion(prompt: "Which color do you prefer?", choices: ["red", "green", "blue"], allowsMultiple: false),
        KagentQuestion(
            prompt: "Which toppings would you like?", choices: ["cheese", "olives", "basil"], allowsMultiple: true)
    ])

    static let singleRequest = KagentQuestionRequest(id: requestID, taskID: taskID, questions: [
        KagentQuestion(prompt: "Which city?", choices: [], allowsMultiple: false)
    ])

    static func requestPayload(
        type: String = KagentTurnEventMapper.askUserRequestType, id: String = requestID,
        questions: String = twoQuestions
    ) -> String {
        #"{"type": "\#(type)", "id": "\#(id)", "questions": \#(questions)}"#
    }

    // MARK: Frames

    /// The events a status update carries: the task it names, the state it moves to, and the time
    /// the server recorded, when it said one.
    static func statusUpdate(
        _ state: A2ATaskState, taskID: String = taskID, message: String = "", timestamp: Date? = nil
    ) -> [KagentTurnEvent] {
        var events: [KagentTurnEvent] = []
        if !taskID.isEmpty { events.append(.taskStarted(id: taskID, contextID: taskID)) }
        events.append(.stateChanged(KagentTurnState(state)))
        if let timestamp { events.append(.statusTimestamp(timestamp)) }
        return events
    }

    static func artifactUpdate(
        _ parts: [A2APart], artifactID: String = "artifact-1", taskID: String = taskID, append: Bool = false,
        lastChunk: Bool = false, metadata: [String: A2AJSONValue]? = nil
    ) -> A2AArtifactUpdate {
        A2AArtifactUpdate(
            taskID: taskID, contextID: sessionID,
            artifact: A2AArtifact(
                artifactID: artifactID, name: "", description: "", parts: parts, metadata: metadata ?? [:],
                extensions: []
            ),
            appends: append, isLastChunk: lastChunk, metadata: metadata ?? [:]
        )
    }

    /// A task as a stream's first frame or a polled answer carries it.
    static func task(
        state: A2ATaskState = .working, taskID: String = taskID, artifacts: [A2AArtifact] = [],
        history: [A2AMessage] = [], metadata: [String: A2AJSONValue] = [:], statusTimestamp: Date? = nil,
        contextID: String = sessionID
    ) -> A2ATask {
        A2ATask(
            id: taskID, contextID: contextID,
            status: A2ATaskStatus(state: state, message: nil, timestamp: statusTimestamp),
            artifacts: artifacts, history: history, metadata: metadata
        )
    }

    /// A task snapshot, as a re-attached stream's first frame carries it.
    static func taskSnapshot(
        state: A2ATaskState = .working, taskID: String = taskID, artifacts: [A2AArtifact] = [],
        history: [A2AMessage] = [], metadata: [String: A2AJSONValue] = [:]
    ) -> A2ATask {
        task(state: state, taskID: taskID, artifacts: artifacts, history: history, metadata: metadata)
    }

    static func artifact(
        _ parts: [A2APart], id: String = "artifact-1", metadata: [String: A2AJSONValue]? = nil
    ) -> A2AArtifact {
        A2AArtifact(
            artifactID: id, name: "", description: "", parts: parts, metadata: metadata ?? [:], extensions: []
        )
    }

    static func metadata(_ pairs: [String: A2AJSONValue]) -> [String: A2AJSONValue] {
        pairs
    }

    static func timeline(_ date: Date) -> [String: A2AJSONValue] {
        [KagentTurnEventMapper.timelinePositionKey: .string(A2ATimestamp.wireString(from: date))]
    }

    static func taskUsage(input: Int, output: Int, total: Int) -> TokenUsage {
        TokenUsage(promptTokens: input, completionTokens: output, totalTokens: total)
    }

    static func artifactUsage(prompt: Int, candidates: Int, total: Int) -> TokenUsage {
        TokenUsage(promptTokens: prompt, completionTokens: candidates, totalTokens: total)
    }

    /// The event a stream frame carries, as the owner's stream reads it.
    static func result(for event: KagentTurnEvent) -> KagentTurnEvent? {
        event
    }
}