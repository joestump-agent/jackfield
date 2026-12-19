//
//  KagentTurnHumanInputTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
import XCTest
@testable import openclient_llm

/// What `KagentTurnEventMapper` reads of kagent's human-in-the-loop extension and of a model's
/// thinking: the questions `ask_user` parks a turn on, the answer to them, and thought parts.
@MainActor
final class KagentTurnHumanInputTests: XCTestCase {
    // MARK: - Questions on a stream

    func test_stream_askUserRequest_isAskedBeforeTheTurnEnds_andItsProseIsNotAReply() {
        // Given: the frames a live server sent for a turn that called `ask_user`.
        let events = events(for: [
            KagentTurnFixtures.statusUpdate(.working),
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.askUserCall()], artifactID: "call"),
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.askUserWaiting()], artifactID: "waiting"),
            KagentTurnFixtures.questionUpdate()
        ])

        // Then: the call still waits for its result, and the status text only repeats the questions.
        XCTAssertEqual(events.count, 5)
        XCTAssertEqual(events.first, .taskStarted(id: KagentTurnFixtures.taskID))
        guard case .toolCall(let call) = events[2] else { return XCTFail("Expected the call") }
        XCTAssertEqual(call.id, "call/0")
        XCTAssertEqual(call.name, "ask_user")
        XCTAssertNil(call.response)
        XCTAssertEqual(Array(events.suffix(2)), [
            .questionAsked(KagentTurnFixtures.request),
            .finished(.inputRequired)
        ])
    }

    func test_stream_askUserResult_afterTheAnswer_isTheCallsResult() {
        // Given: the turn resumed, and `ask_user` answers its call with what the user said.
        let events = events(for: [
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.askUserResult()], artifactID: "result")
        ])

        // Then
        guard case .toolResult(let result)? = events.last else { return XCTFail("Expected the result") }
        XCTAssertEqual(result.callID, "call-ask")
        XCTAssertEqual(result.response, #"{"result":"answered"}"#)
    }

    func test_stream_inputRequiredWithoutTheExtension_isNoQuestion() {
        // Given: the payload is there, but the message does not declare the extension.
        let status = KagentTurnFixtures.questionStatus(declaresExtension: false)

        // When
        let events = events(for: [KagentTurnFixtures.questionUpdate(status)])

        // Then: the turn ends waiting, with the prose as the agent's text.
        XCTAssertEqual(events, [
            .taskStarted(id: KagentTurnFixtures.taskID),
            .finished(.inputRequired),
            .textReplaced(id: "question-1", text: "Which color do you prefer?; Which toppings would you like?")
        ])
    }

    // MARK: - Reading a request

    func test_questionRequest_toolApproval_isNotAQuestion() {
        // Given
        let payload = #"{"type":"tool_approval_request","hint":"Approve?","tools":[{"id":"t","name":"bash"}]}"#

        // When / Then
        XCTAssertNil(request(in: KagentTurnFixtures.questionStatus(payload: payload)))
    }

    func test_questionRequest_malformed_isNotAQuestion() {
        // When / Then: no id, no questions, a question that is not an object or has no text, and too
        // many of them.
        let tooMany = "[" + Array(repeating: #"{"question":"Q"}"#, count: 11).joined(separator: ",") + "]"
        for payload in [
            KagentTurnFixtures.requestPayload(id: ""),
            KagentTurnFixtures.requestPayload(questions: "[]"),
            KagentTurnFixtures.requestPayload(questions: #"["Which color?"]"#),
            KagentTurnFixtures.requestPayload(questions: #"[{"question":"Which?"},{"choices":["a","b"]}]"#),
            KagentTurnFixtures.requestPayload(questions: #"[{"question":"  "}]"#),
            KagentTurnFixtures.requestPayload(questions: tooMany),
            #"{"type":"ask_user_request","id":"r"}"#
        ] {
            XCTAssertNil(request(in: KagentTurnFixtures.questionStatus(payload: payload)), payload)
        }
    }

    func test_questionRequest_isBounded_andReadsOnlyTextChoices() throws {
        // Given: an oversized prompt, 25 choices, one of them oversized and one not text.
        let longPrompt = String(repeating: "p", count: 3_000)
        let choices = (["\"" + String(repeating: "c", count: 300) + "\"", "7"] + (1...23).map { "\"choice \($0)\"" })
            .joined(separator: ",")
        let questions = #"[{"question":"\#(longPrompt)","choices":[\#(choices)],"multiple":"yes"}]"#

        // When
        let payload = KagentTurnFixtures.requestPayload(questions: questions)
        let request = try XCTUnwrap(request(in: KagentTurnFixtures.questionStatus(payload: payload)))

        // Then
        let question = try XCTUnwrap(request.questions.first)
        XCTAssertEqual(question.prompt.count, KagentQuestion.maximumPromptLength)
        XCTAssertEqual(question.choices.count, KagentQuestion.maximumChoices)
        XCTAssertEqual(question.choices.first?.count, KagentQuestion.maximumChoiceLength)
        XCTAssertEqual(question.choices.dropFirst().first, "choice 1")
        // Only a boolean says that several choices may be picked.
        XCTAssertFalse(question.allowsMultiple)
    }

    func test_questionRequest_ofAStatusThatIsNotInputRequired_isNil() {
        // Given
        var status = KagentTurnFixtures.questionStatus()
        status.state = .completed

        // When / Then
        XCTAssertNil(request(in: status))
    }

    // MARK: - Answering

    func test_answerMetadata_carriesOneEntryPerQuestionInOrder() throws {
        // When
        let metadata = KagentTurnEventMapper.answerMetadata(
            requestID: "adk-1", answers: [["green"], ["cheese", "basil"]]
        )

        // Then
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: metadata.jsonUTF8Data()) as? [String: Any]
        )
        let payload = try XCTUnwrap(json[KagentTurnEventMapper.humanInputExtensionURI] as? [String: Any])
        XCTAssertEqual(payload["type"] as? String, "ask_user_response")
        XCTAssertEqual(payload["id"] as? String, "adk-1")
        let answers = try XCTUnwrap(payload["answers"] as? [[String: [String]]])
        XCTAssertEqual(answers, [["answer": ["green"]], ["answer": ["cheese", "basil"]]])
    }

    func test_answerText_isOneLinePerQuestion_andSkippedOnesSaySo() {
        // When
        let answers: [KagentQuestionAnswer] = [.answered(["cheese", "basil"]), .skipped]

        // Then: the transcript reads the skip as the user's; the agent is told what to do about it.
        XCTAssertEqual(KagentQuestionAnswer.text(answers), "cheese, basil\nSkipped")
        XCTAssertEqual(answers.map(\.values), [["cheese", "basil"], [KagentQuestionAnswer.skippedAnswer]])
    }

    // MARK: - Thinking

    func test_stream_thoughtParts_areThinking_andNotPartOfTheReply() {
        // Given: an artifact streams its thinking, then its answer.
        let thought = KagentTurnFixtures.thoughtPart("Let me ")
        let more = KagentTurnFixtures.thoughtPart("check.")
        let events = events(for: [
            KagentTurnFixtures.artifactUpdate([thought]),
            KagentTurnFixtures.artifactUpdate([more], append: true),
            KagentTurnFixtures.artifactUpdate([KagentTurnFixtures.textPart("It is 4.")], append: true),
            KagentTurnFixtures.artifactUpdate(
                [KagentTurnFixtures.thoughtPart("Let me check."), KagentTurnFixtures.textPart("It is 4.")],
                lastChunk: true
            )
        ])

        // Then
        XCTAssertEqual(Array(events.dropFirst()), [
            .thoughtReplaced(id: "artifact-1/thought", text: "Let me "),
            .thoughtAppended(id: "artifact-1/thought", text: "check."),
            .textReplaced(id: "artifact-1", text: "It is 4."),
            .thoughtReplaced(id: "artifact-1/thought", text: "Let me check."),
            .textReplaced(id: "artifact-1", text: "It is 4.")
        ])
    }

    func test_toolActivities_carryTheUsageOfTheModelResponseThatMadeTheCall() {
        // Given
        let usage = KagentTurnFixtures.metadata([
            KagentTurnEventMapper.artifactUsageKey: KagentTurnFixtures.artifactUsage(
                prompt: 1450, candidates: 81, total: 1531
            )
        ])
        let call = KagentTurnFixtures.artifact([KagentTurnFixtures.askUserCall()], id: "call", metadata: usage)
        let result = KagentTurnFixtures.artifact([KagentTurnFixtures.askUserResult()], id: "result", metadata: usage)

        // When / Then: a result is not a model response.
        XCTAssertEqual(
            KagentTurnEventMapper.toolActivities(in: call).map(\.usage),
            [TokenUsage(promptTokens: 1450, completionTokens: 81, totalTokens: 1531)]
        )
        XCTAssertEqual(KagentTurnEventMapper.toolActivities(in: result).map(\.usage), [nil])
    }

    // MARK: - Stored transcripts

    func test_entries_parkedTask_endsOnItsQuestion() {
        // Given: a task read back while it still waits for the answer.
        var task = KagentTurnFixtures.task(
            state: .inputRequired,
            artifacts: [
                KagentTurnFixtures.artifact([KagentTurnFixtures.askUserCall()], id: "call"),
                KagentTurnFixtures.artifact([KagentTurnFixtures.askUserWaiting()], id: "waiting")
            ],
            history: [KagentTurnFixtures.message(role: .user, id: "user-1", text: "Ask me")]
        )
        task.status = KagentTurnFixtures.questionStatus()

        // When
        let entries = KagentTurnEventMapper.entries(for: task)

        // Then: the questions are a request, not a reply and not an unsupported ending.
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.first, .message(id: "user-1", role: .user, text: "Ask me"))
        guard case .tool(let call) = entries[1] else { return XCTFail("Expected the call") }
        XCTAssertNil(call.response)
        XCTAssertEqual(entries.last, .questionAsked(KagentTurnFixtures.request))
    }

    func test_entries_answeredTask_putsTheAnswerWhereTheTimelineDoes() {
        // Given: kagent returns the user's messages and the artifacts as two lists.
        let task = KagentTurnFixtures.task(
            state: .completed,
            artifacts: [
                artifact([KagentTurnFixtures.thoughtPart("I should ask."), KagentTurnFixtures.askUserCall()],
                         id: "call", at: "2026-12-15T20:36:58.129Z"),
                artifact([KagentTurnFixtures.askUserWaiting()], id: "waiting", at: "2026-12-15T20:36:58.132Z"),
                artifact([KagentTurnFixtures.askUserResult()], id: "result", at: "2026-12-15T20:52:49.419Z"),
                artifact([KagentTurnFixtures.textPart("Green it is.")], id: "reply", at: "2026-12-15T20:52:50.291Z")
            ],
            history: [
                message(.user, id: "user-1", text: "Ask me", at: "2026-12-15T20:36:56.961Z"),
                // The request is kept in the history as an agent message, which the call already shows.
                message(.agent, id: "question-1", text: "Which color?", at: "2026-12-15T20:36:58.139Z"),
                message(.user, id: "user-2", text: "green", at: "2026-12-15T20:52:48.757Z")
            ]
        )

        // When
        let entries = KagentTurnEventMapper.entries(for: task)

        // Then
        XCTAssertEqual(entries.map(Self.label), [
            "user:Ask me", "thought:I should ask.", "call:ask_user", "user:green", "result:ask_user",
            "agent:Green it is."
        ])
    }

    func test_entries_withoutAPlaceForEveryItem_keepTheUsersMessagesFirst() {
        // Given: one artifact has no timeline position.
        let task = KagentTurnFixtures.task(
            state: .completed,
            artifacts: [
                artifact([KagentTurnFixtures.askUserCall()], id: "call", at: "2026-12-15T20:36:58.129Z"),
                KagentTurnFixtures.artifact([KagentTurnFixtures.textPart("Green it is.")], id: "reply")
            ],
            history: [
                message(.user, id: "user-1", text: "Ask me", at: "2026-12-15T20:36:56.961Z"),
                message(.user, id: "user-2", text: "green", at: "2026-12-15T20:52:48.757Z")
            ]
        )

        // When / Then
        XCTAssertEqual(KagentTurnEventMapper.entries(for: task).map(Self.label), [
            "user:Ask me", "user:green", "call:ask_user", "agent:Green it is."
        ])
    }

    // MARK: - Private

    private func events(for responses: [Lf_A2a_V1_StreamResponse]) -> [KagentTurnEvent] {
        var turn = KagentTurnEventMapper.Turn()
        return responses.flatMap { turn.events(for: .message($0)) }
    }

    private func request(in status: Lf_A2a_V1_TaskStatus) -> KagentQuestionRequest? {
        KagentTurnEventMapper.questionRequest(in: status, taskID: KagentTurnFixtures.taskID)
    }

    private func artifact(_ parts: [Lf_A2a_V1_Part], id: String, at time: String) -> Lf_A2a_V1_Artifact {
        KagentTurnFixtures.artifact(parts, id: id, metadata: KagentTurnFixtures.timeline(time))
    }

    private func message(_ role: Lf_A2a_V1_Role, id: String, text: String, at time: String) -> Lf_A2a_V1_Message {
        KagentTurnFixtures.message(role: role, id: id, text: text, metadata: KagentTurnFixtures.timeline(time))
    }

    private static func label(_ entry: KagentTranscriptEntry) -> String {
        switch entry {
        case .message(_, let role, let text, _, _): "\(role == .user ? "user" : "agent"):\(text)"
        case .thought(_, let text): "thought:\(text)"
        case .tool(let activity): "\(activity.response == nil ? "call" : "result"):\(activity.name)"
        case .a2ui(let batch): "a2ui:\(batch.id)"
        case .turnEnded(_, let state): "ended:\(state)"
        case .questionAsked(let request): "question:\(request.id)"
        case .turnRunning(let taskID): "running:\(taskID)"
        }
    }
}
