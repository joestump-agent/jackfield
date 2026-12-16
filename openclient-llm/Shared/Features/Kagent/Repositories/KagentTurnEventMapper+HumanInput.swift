//
//  KagentTurnEventMapper+HumanInput.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import SwiftProtobuf

/// kagent's human-in-the-loop extension as far as the chat speaks it: the questions an agent asks
/// with `ask_user`, and the answer to them. A request is agent-authored content, read as data
/// and bounded; anything that is not a well-formed request is no request.
nonisolated extension KagentTurnEventMapper {
    nonisolated static let askUserRequestType = "ask_user_request"
    nonisolated static let askUserResponseType = "ask_user_response"
    /// kagent's built-in tool that asks. It answers its own call with a `pending` result while it
    /// waits, and with the answers once the turn resumes.
    nonisolated static let askUserToolName = "ask_user"

    // MARK: - Requests

    /// The questions a status waits on. Only an `input-required` status whose message declares
    /// the extension and carries a whole `ask_user_request` is one: a tool approval, a request
    /// with more questions than can be answered, and a pause without a payload are not.
    static func questionRequest(in status: Lf_A2a_V1_TaskStatus, taskID: String) -> KagentQuestionRequest? {
        guard status.state == .inputRequired, status.hasMessage, !taskID.isEmpty,
              status.message.extensions.contains(humanInputExtensionURI),
              case .structValue(let payload)? = status.message.metadata.fields[humanInputExtensionURI]?.kind,
              nonEmptyString(payload.fields["type"]) == askUserRequestType,
              let id = nonEmptyString(payload.fields["id"]), id.utf8.count <= 256,
              case .listValue(let list)? = payload.fields["questions"]?.kind,
              !list.values.isEmpty, list.values.count <= KagentQuestionRequest.maximumQuestions else {
            return nil
        }
        var questions: [KagentQuestion] = []
        for value in list.values {
            guard let question = question(value) else { return nil }
            questions.append(question)
        }
        return KagentQuestionRequest(id: id, taskID: taskID, questions: questions)
    }

    /// One question of a request. Without text there is nothing to answer.
    private static func question(_ value: Google_Protobuf_Value) -> KagentQuestion? {
        guard case .structValue(let object)? = value.kind,
              let prompt = nonEmptyString(object.fields["question"]),
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var choices: [String] = []
        if case .listValue(let list)? = object.fields["choices"]?.kind {
            choices = list.values
                .compactMap { nonEmptyString($0) }
                .prefix(KagentQuestion.maximumChoices)
                .map { String($0.prefix(KagentQuestion.maximumChoiceLength)) }
        }
        var allowsMultiple = false
        if case .boolValue(let flag)? = object.fields["multiple"]?.kind { allowsMultiple = flag }
        return KagentQuestion(
            prompt: String(prompt.prefix(KagentQuestion.maximumPromptLength)),
            choices: choices,
            allowsMultiple: allowsMultiple
        )
    }

    // MARK: - Answers

    /// The metadata of the message that answers a request: `ask_user_response` under the
    /// extension's key, with one entry per question in the request's order.
    static func answerMetadata(requestID: String, answers: [[String]]) -> Google_Protobuf_Struct {
        var payload = Google_Protobuf_Struct()
        payload.fields["type"] = Google_Protobuf_Value(stringValue: askUserResponseType)
        payload.fields["id"] = Google_Protobuf_Value(stringValue: requestID)
        let entries = answers.map { answer in
            var entry = Google_Protobuf_Struct()
            entry.fields["answer"] = Google_Protobuf_Value(
                listValue: Google_Protobuf_ListValue(values: answer.map { Google_Protobuf_Value(stringValue: $0) })
            )
            return Google_Protobuf_Value(structValue: entry)
        }
        payload.fields["answers"] = Google_Protobuf_Value(listValue: Google_Protobuf_ListValue(values: entries))
        var metadata = Google_Protobuf_Struct()
        metadata.fields[humanInputExtensionURI] = Google_Protobuf_Value(structValue: payload)
        return metadata
    }

    /// Whether a tool result only says that `ask_user` is waiting for the user. It is not the
    /// call's result: that arrives under the same call id once the question is answered.
    static func isWaitingForAnswer(name: String, response: Google_Protobuf_Value?) -> Bool {
        guard name == askUserToolName, case .structValue(let object)? = response?.kind else { return false }
        return nonEmptyString(object.fields["status"]) == "pending"
    }

    private static func nonEmptyString(_ value: Google_Protobuf_Value?) -> String? {
        guard case .stringValue(let text)? = value?.kind, !text.isEmpty else { return nil }
        return text
    }
}
