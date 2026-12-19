//
//  KagentTurnFixtures+HumanInput.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
@testable import openclient_llm

/// Frames of kagent's human-in-the-loop extension and of a model's thinking, shaped as a live
/// kagent 1.0 server sent them.
nonisolated extension KagentTurnFixtures {
    static let requestID = "adk-57943a37"

    /// The questions of an `ask_user_request`, as JSON.
    static let twoQuestions = """
        [{"question":"Which color do you prefer?","choices":["red","green","blue"],"multiple":false},\
        {"question":"Which toppings would you like?","choices":["cheese","olives","basil"],"multiple":true}]
        """

    /// What `twoQuestions` asks, as the mapper reads it.
    static let request = KagentQuestionRequest(id: requestID, taskID: taskID, questions: [
        KagentQuestion(prompt: "Which color do you prefer?", choices: ["red", "green", "blue"], allowsMultiple: false),
        KagentQuestion(
            prompt: "Which toppings would you like?", choices: ["cheese", "olives", "basil"], allowsMultiple: true
        )
    ])

    /// A request with one question and no choices.
    static let singleRequest = KagentQuestionRequest(id: requestID, taskID: taskID, questions: [
        KagentQuestion(prompt: "Which city?", choices: [], allowsMultiple: false)
    ])

    // MARK: Parts

    /// A text part kagent marks as the model's reasoning rather than its answer.
    static func thoughtPart(_ text: String) -> Lf_A2a_V1_Part {
        var part = textPart(text)
        part.metadata = metadata([KagentTurnEventMapper.thoughtKey: Google_Protobuf_Value(boolValue: true)])
        return part
    }

    // MARK: Questions

    /// The payload of a human-in-the-loop request, as JSON.
    static func requestPayload(
        type: String = KagentTurnEventMapper.askUserRequestType, id: String = requestID,
        questions: String = twoQuestions
    ) -> String {
        #"{"type":"\#(type)","id":"\#(id)","questions":\#(questions)}"#
    }

    /// The status of a turn parked on a request. Its text repeats the questions as prose.
    /// - parameter declaresExtension: Whether the message lists the extension, as kagent's do.
    static func questionStatus(
        payload: String = requestPayload(), declaresExtension: Bool = true, timeline: String? = nil
    ) -> Lf_A2a_V1_TaskStatus {
        var status = Lf_A2a_V1_TaskStatus()
        status.state = .inputRequired
        status.message.role = .agent
        status.message.messageID = "question-1"
        status.message.parts = [textPart("Which color do you prefer?; Which toppings would you like?")]
        if declaresExtension {
            status.message.extensions = [KagentTurnEventMapper.humanInputExtensionURI]
        }
        var fields = [KagentTurnEventMapper.humanInputExtensionURI: jsonValue(payload)]
        if let timeline {
            fields[KagentTurnEventMapper.timelinePositionKey] = KagentTransportFixtures.text(timeline)
        }
        status.message.metadata = metadata(fields)
        return status
    }

    static func questionUpdate(
        _ status: Lf_A2a_V1_TaskStatus = questionStatus(), taskID: String = taskID
    ) -> Lf_A2a_V1_StreamResponse {
        var response = Lf_A2a_V1_StreamResponse()
        var update = Lf_A2a_V1_TaskStatusUpdateEvent()
        update.taskID = taskID
        update.contextID = sessionID
        update.status = status
        response.payload = .statusUpdate(update)
        return response
    }

    /// The call `ask_user` makes, its answer that it waits, and its result once the user answered.
    static func askUserCall(callID: String = "call-ask") -> Lf_A2a_V1_Part {
        toolPart(
            type: "function_call", name: KagentTurnEventMapper.askUserToolName, callID: callID,
            payload: #"{"questions":\#(twoQuestions)}"#
        )
    }

    static func askUserWaiting(callID: String = "call-ask") -> Lf_A2a_V1_Part {
        toolPart(
            type: "function_response", name: KagentTurnEventMapper.askUserToolName, callID: callID,
            payload: #"{"status":"pending","questions":\#(twoQuestions)}"#
        )
    }

    static func askUserResult(callID: String = "call-ask") -> Lf_A2a_V1_Part {
        toolPart(
            type: "function_response", name: KagentTurnEventMapper.askUserToolName, callID: callID,
            payload: #"{"result":"answered"}"#
        )
    }

    // MARK: Scripted events

    /// The artifact update a scripted stream tells an A2UI batch with; anything else is no frame.
    static func a2uiResponse(for event: KagentTurnEvent) -> Lf_A2a_V1_StreamResponse? {
        guard case .a2ui(let batch) = event else { return nil }
        let messages = batch.messages.compactMap { String(bytes: $0, encoding: .utf8) }
        return artifactUpdate([a2uiPart(messages)], artifactID: "a2ui-artifact")
    }

    /// The frame that maps back to an event of thinking or of a question.
    static func humanInputResponse(for event: KagentTurnEvent) -> Lf_A2a_V1_StreamResponse? {
        func artifactID(_ id: String) -> String { id.hasSuffix("/thought") ? String(id.dropLast(8)) : id }
        switch event {
        case .thoughtReplaced(let id, let text):
            return artifactUpdate([thoughtPart(text)], artifactID: artifactID(id))
        case .thoughtAppended(let id, let text):
            return artifactUpdate([thoughtPart(text)], artifactID: artifactID(id), append: true)
        case .questionAsked(let request):
            let questions = request.questions.map { question -> [String: Any] in
                ["question": question.prompt, "choices": question.choices, "multiple": question.allowsMultiple]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: questions),
                  let json = String(data: data, encoding: .utf8) else {
                return nil
            }
            return questionUpdate(
                questionStatus(payload: requestPayload(id: request.id, questions: json)), taskID: request.taskID
            )
        default:
            return nil
        }
    }
}
