//
//  KagentTurnEventMapper.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// `KagentTurnEventMapper`, the one place outside `Generated/` that names the wire shapes of the
/// kagent extensions: it maps A2A feature models to the turn events and transcript entries the
/// agent chat shows.
@MainActor
final class KagentTurnEventMapperTests: XCTestCase {
    // MARK: - State mapping

    func test_state_mapsEveryTaskStateToItsTurnState() {
        XCTAssertEqual(KagentTurnEventMapper.state(.submitted), .submitted)
        XCTAssertEqual(KagentTurnEventMapper.state(.working), .working)
        XCTAssertEqual(KagentTurnEventMapper.state(.completed), .completed)
        XCTAssertEqual(KagentTurnEventMapper.state(.failed), .failed)
        XCTAssertEqual(KagentTurnEventMapper.state(.canceled), .cancelled)
        XCTAssertEqual(KagentTurnEventMapper.state(.rejected), .rejected)
        XCTAssertEqual(KagentTurnEventMapper.state(.inputRequired), .inputRequired)
        XCTAssertEqual(KagentTurnEventMapper.state(.authRequired), .authRequired)
        XCTAssertEqual(KagentTurnEventMapper.state(.unspecified), .unknown)
    }

    // MARK: - Text and thinking

    func test_text_joinsTextPartsAndLeavesThinkingOutOfTheAnswer() {
        let parts: [A2APart] = [
            .text(A2ATextPart(text: "Hello, ", mediaType: "text/plain", metadata: [:])),
            .text(A2ATextPart(
                text: "world", mediaType: "text/plain",
                metadata: [KagentTurnEventMapper.thoughtKey: .bool(true)]
            )),
            .text(A2ATextPart(text: "again", mediaType: "text/plain", metadata: [:])),
            .file(A2AFilePart(
                content: .url("https://x.test/a.png"), filename: "a.png",
                mediaType: "image/png", metadata: [:]
            )),
        ]
        XCTAssertEqual(KagentTurnEventMapper.text(of: parts), "Hello, again")
    }

    func test_thoughtText_joinsOnlyTheThinkingParts() {
        let parts: [A2APart] = [
            .text(A2ATextPart(
                text: "weighing options", mediaType: "text/plain",
                metadata: [KagentTurnEventMapper.thoughtKey: .bool(true)]
            )),
            .text(A2ATextPart(text: "The answer", mediaType: "text/plain", metadata: [:])),
            .text(A2ATextPart(
                text: " and more", mediaType: "text/plain",
                metadata: [KagentTurnEventMapper.thoughtKey: .bool(true)]
            )),
        ]
        XCTAssertEqual(KagentTurnEventMapper.thoughtText(of: parts), "weighing options and more")
        XCTAssertEqual(KagentTurnEventMapper.thoughtID(forArtifact: "art-1"), "art-1/thought")
    }

    // MARK: - Token usage

    func test_taskUsage_readsTheUsageExtensionKey() {
        let metadata: [String: A2AJSONValue] = [
            KagentTurnEventMapper.taskUsageKey: .object([
                "inputTokens": .number(10),
                "outputTokens": .number(20),
                "totalTokens": .number(30),
            ]),
        ]
        let usage = KagentTurnEventMapper.taskUsage(in: metadata)
        XCTAssertEqual(usage?.promptTokens, 10)
        XCTAssertEqual(usage?.completionTokens, 20)
        XCTAssertEqual(usage?.totalTokens, 30)
    }

    func test_taskUsage_withNoTotal_addsInputAndOutput() {
        let metadata: [String: A2AJSONValue] = [
            KagentTurnEventMapper.taskUsageKey: .object([
                "inputTokens": .number(7),
                "outputTokens": .number(8),
            ]),
        ]
        XCTAssertEqual(KagentTurnEventMapper.taskUsage(in: metadata)?.totalTokens, 15)
    }

    func test_taskUsage_withZeroTotalIsNoUsage() {
        let metadata: [String: A2AJSONValue] = [
            KagentTurnEventMapper.taskUsageKey: .object([
                "inputTokens": .number(0),
                "outputTokens": .number(0),
                "totalTokens": .number(0),
            ]),
        ]
        XCTAssertNil(KagentTurnEventMapper.taskUsage(in: metadata))
    }

    func test_artifactUsage_readsTheArtifactUsageKey() {
        let metadata: [String: A2AJSONValue] = [
            KagentTurnEventMapper.artifactUsageKey: .object([
                "promptTokenCount": .number(5),
                "candidatesTokenCount": .number(6),
            ]),
        ]
        let usage = KagentTurnEventMapper.artifactUsage(in: metadata)
        XCTAssertEqual(usage?.promptTokens, 5)
        XCTAssertEqual(usage?.completionTokens, 6)
        XCTAssertEqual(usage?.totalTokens, 11)
    }

    func test_latestArtifactUsage_isTheLastArtifactThatCarriesOne() {
        func artifact(_ id: String, usage: [String: A2AJSONValue]?) -> A2AArtifact {
            A2AArtifact(
                artifactID: id, name: id, description: "", parts: [],
                metadata: usage.map { [KagentTurnEventMapper.artifactUsageKey: .object($0)] } ?? [:],
                extensions: []
            )
        }
        let artifacts = [
            artifact("a", usage: ["promptTokenCount": .number(1), "candidatesTokenCount": .number(1)]),
            artifact("b", usage: nil),
            artifact("c", usage: ["promptTokenCount": .number(3), "candidatesTokenCount": .number(4)]),
        ]
        XCTAssertEqual(KagentTurnEventMapper.latestArtifactUsage(in: artifacts)?.totalTokens, 7)
    }

    func test_timed_attachesTheTurnSecondsToTheUsage() {
        let usage = TokenUsage(promptTokens: 1, completionTokens: 2, totalTokens: 3)
        let timed = KagentTurnEventMapper.timed(usage, by: 4.5)
        XCTAssertEqual(timed?.generationSeconds, 4.5)
        XCTAssertEqual(timed?.totalTokens, 3)
        XCTAssertEqual(
            KagentTurnEventMapper.turnSeconds(
                from: Date(timeIntervalSince1970: 100), to: Date(timeIntervalSince1970: 104.5)
            ),
            4.5
        )
        XCTAssertNil(KagentTurnEventMapper.turnSeconds(from: nil, to: Date()))
    }

    // MARK: - Human-in-the-loop questions

    func test_questionRequest_readsAnInputRequiredStatusCarryingAnAskUserRequest() throws {
        let message = A2AMessage(
            messageID: "m1", contextID: "c1", taskID: "t1", role: .agent,
            parts: [.text(A2ATextPart(text: "Which?", mediaType: "text/plain", metadata: [:]))],
            metadata: [
                KagentTurnEventMapper.humanInputExtensionURI: .object([
                    "type": .string(KagentTurnEventMapper.askUserRequestType),
                    "id": .string("req-1"),
                    "questions": .array([
                        .object([
                            "question": .string("Which route?"),
                            "choices": .array([.string("Fast"), .string("Scenic")]),
                            "multiple": .bool(true),
                        ]),
                    ]),
                ]),
            ],
            extensions: [KagentTurnEventMapper.humanInputExtensionURI],
            referenceTaskIDs: []
        )
        let status = A2ATaskStatus(state: .inputRequired, message: message, timestamp: nil)
        let request = try XCTUnwrap(KagentTurnEventMapper.questionRequest(in: status, taskID: "t1"))
        XCTAssertEqual(request.id, "req-1")
        XCTAssertEqual(request.taskID, "t1")
        XCTAssertEqual(request.questions.count, 1)
        XCTAssertEqual(request.questions.first?.prompt, "Which route?")
        XCTAssertEqual(request.questions.first?.choices, ["Fast", "Scenic"])
        XCTAssertTrue(request.questions.first?.allowsMultiple == true)
    }

    func test_questionRequest_needsAnInputRequiredStatusAndAPayload() {
        let message = A2AMessage(
            messageID: "m1", contextID: "c1", taskID: "t1", role: .agent,
            parts: [],
            metadata: [
                KagentTurnEventMapper.humanInputExtensionURI: .object([
                    "type": .string(KagentTurnEventMapper.askUserRequestType),
                    "id": .string("req-1"),
                    "questions": .array([.object(["question": .string("Q")])]),
                ]),
            ],
            extensions: [KagentTurnEventMapper.humanInputExtensionURI],
            referenceTaskIDs: []
        )
        // A working status is not a question, however it carries the payload.
        XCTAssertNil(KagentTurnEventMapper.questionRequest(
            in: A2ATaskStatus(state: .working, message: message, timestamp: nil), taskID: "t1"
        ))
        // An empty task id names no task to answer to.
        XCTAssertNil(KagentTurnEventMapper.questionRequest(
            in: A2ATaskStatus(state: .inputRequired, message: message, timestamp: nil), taskID: ""
        ))
        // A message without the extension carries no question.
        let bare = A2AMessage(
            messageID: "m2", contextID: "c1", taskID: "t1", role: .agent, parts: [],
            metadata: [:], extensions: [], referenceTaskIDs: []
        )
        XCTAssertNil(KagentTurnEventMapper.questionRequest(
            in: A2ATaskStatus(state: .inputRequired, message: bare, timestamp: nil), taskID: "t1"
        ))
    }

    func test_answerMetadata_putsOneEntryPerQuestionUnderTheExtension() throws {
        let metadata = KagentTurnEventMapper.answerMetadata(
            requestID: "req-1", answers: [["Fast"], ["Scenic", "Blue"]]
        )
        let payload = try XCTUnwrap(metadata[KagentTurnEventMapper.humanInputExtensionURI])
        guard case .object(let fields) = payload else { return XCTFail("Expected an object") }
        XCTAssertEqual(fields["type"], .string(KagentTurnEventMapper.askUserResponseType))
        XCTAssertEqual(fields["id"], .string("req-1"))
        guard case .array(let entries)? = fields["answers"] else { return XCTFail("Expected answers") }
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0], .object(["answer": .array([.string("Fast")])]))
        XCTAssertEqual(entries[1], .object(["answer": .array([.string("Scenic"), .string("Blue")])]))
    }

    func test_isWaitingForAnswer_isAnAskUserCallThatSaysPending() {
        XCTAssertTrue(KagentTurnEventMapper.isWaitingForAnswer(
            name: KagentTurnEventMapper.askUserToolName, response: .object(["status": .string("pending")])
        ))
        XCTAssertFalse(KagentTurnEventMapper.isWaitingForAnswer(
            name: KagentTurnEventMapper.askUserToolName, response: .object(["status": .string("done")])
        ))
        XCTAssertFalse(KagentTurnEventMapper.isWaitingForAnswer(
            name: "other", response: .object(["status": .string("pending")])
        ))
    }

    // MARK: - Tool calls

    func test_toolActivity_readsAFunctionCallAndItsResult() throws {
        let call = A2APart.data(A2ADataPart(
            data: .object([
                "id": .string("call-1"),
                "name": .string("get_weather"),
                "args": .object(["city": .string("Paris")]),
            ]),
            mediaType: "application/json",
            metadata: [KagentTurnEventMapper.partTypeKey: .string("function_call")]
        ))
        let activity = try XCTUnwrap(KagentTurnEventMapper.toolActivity(call, artifactID: "art-1", index: 0))
        XCTAssertEqual(activity.id, "art-1/0")
        XCTAssertEqual(activity.callID, "call-1")
        XCTAssertEqual(activity.name, "get_weather")
        XCTAssertEqual(activity.arguments, #"{"city":"Paris"}"#)
        XCTAssertNil(activity.response)

        let result = A2APart.data(A2ADataPart(
            data: .object([
                "id": .string("call-1"),
                "name": .string("get_weather"),
                "response": .object(["temp": .number(18)]),
            ]),
            mediaType: "application/json",
            metadata: [KagentTurnEventMapper.partTypeKey: .string("function_response")]
        ))
        let resultActivity = try XCTUnwrap(
            KagentTurnEventMapper.toolActivity(result, artifactID: "art-1", index: 1)
        )
        XCTAssertEqual(resultActivity.response, #"{"temp":18}"#)
    }

    func test_toolActivities_carriesTheArtifactsUsageOnItsCalls() throws {
        let artifact = A2AArtifact(
            artifactID: "art-1", name: "Report", description: "",
            parts: [
                .data(A2ADataPart(
                    data: .object(["name": .string("search"), "args": .object([:])]),
                    mediaType: "application/json",
                    metadata: [KagentTurnEventMapper.partTypeKey: .string("function_call")]
                )),
            ],
            metadata: [KagentTurnEventMapper.artifactUsageKey: .object([
                "promptTokenCount": .number(3), "candidatesTokenCount": .number(4),
            ])],
            extensions: []
        )
        let activities = KagentTurnEventMapper.toolActivities(in: artifact)
        XCTAssertEqual(activities.count, 1)
        XCTAssertEqual(activities.first?.usage?.totalTokens, 7)
    }

    func test_toolActivity_aCallAsKagentSendsIt_isReadFromThePartsMetadata() throws {
        // Given: a call and its result as kagent's ADK adapter writes them. `canonicalizeADKPart`
        // (kagent-dev/kagent db28452a, go/adk/pkg/a2a/metadata.go) puts the part type in the
        // part's metadata; the payload is the call.
        let callJSON = #"{"data": {"id": "call_1", "name": "get_weather", "args": {"city": "Paris"}}, "#
            + #""metadata": {"kagent.dev/a2a/part-type": "function_call"}}"#
        let resultJSON = #"{"data": {"id": "call_1", "name": "get_weather", "response": {"temp": 18}}, "#
            + #""metadata": {"kagent.dev/a2a/part-type": "function_response"}}"#
        let call = try XCTUnwrap(A2APart(wire: JSONDecoder().decode(A2AWire.Part.self, from: Data(callJSON.utf8))))
        let result = try XCTUnwrap(
            A2APart(wire: JSONDecoder().decode(A2AWire.Part.self, from: Data(resultJSON.utf8)))
        )

        // When
        let callActivity = KagentTurnEventMapper.toolActivity(call, id: "art-1#0")
        let resultActivity = KagentTurnEventMapper.toolActivity(result, id: "art-2#0")

        // Then
        XCTAssertEqual(callActivity?.callID, "call_1")
        XCTAssertEqual(callActivity?.name, "get_weather")
        XCTAssertEqual(callActivity?.arguments, #"{"city":"Paris"}"#)
        XCTAssertNil(callActivity?.response)
        XCTAssertEqual(resultActivity?.callID, "call_1")
        XCTAssertEqual(resultActivity?.response, #"{"temp":18}"#)
    }

    func test_toolActivity_aPartTypeOnlyInThePayload_isNotAToolCall() {
        // Given: the key in the payload, where kagent never puts it.
        let part = A2APart.data(A2ADataPart(
            data: .object([
                KagentTurnEventMapper.partTypeKey: .string("function_call"),
                "name": .string("get_weather"),
                "args": .object([:]),
            ]),
            mediaType: "application/json", metadata: [:]
        ))

        // Then
        XCTAssertNil(KagentTurnEventMapper.toolActivity(part, id: "art-1"))
    }

    // MARK: - A2UI

    func test_isA2UI_isADataPartWhoseMetadataNamesTheA2UIMIMEType() {
        let a2ui = A2APart.data(A2ADataPart(
            data: .array([.object([:])]), mediaType: KagentTurnEventMapper.a2uiMIMEType,
            metadata: ["mimeType": .string(KagentTurnEventMapper.a2uiMIMEType)]
        ))
        let plain = A2APart.data(A2ADataPart(
            data: .array([.object([:])]), mediaType: "application/json",
            metadata: ["mimeType": .string("application/json")]
        ))
        XCTAssertTrue(KagentTurnEventMapper.isA2UI(a2ui))
        XCTAssertFalse(KagentTurnEventMapper.isA2UI(plain))
    }

    func test_a2uiRendererMetadata_advertisesTheCatalogsUnderTheProtocolVersion() throws {
        let metadata = KagentTurnEventMapper.a2uiRendererMetadata(catalogIDs: ["basic", "jackfield"])
        let data = try metadata.jsonUTF8Data()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let capabilities = try XCTUnwrap(
            object[KagentTurnEventMapper.a2uiRendererCapabilitiesKey] as? [String: Any]
        )
        let version = try XCTUnwrap(
            capabilities[KagentTurnEventMapper.a2uiVersion] as? [String: Any]
        )
        XCTAssertEqual(version["supportedCatalogIds"] as? [String], ["basic", "jackfield"])
    }

    func test_a2uiMessages_andSurfaceID_readTheMessagesOfADataPart() throws {
        let part = A2APart.data(A2ADataPart(
            data: .array([.object(["createSurface": .object(["surfaceId": .string("surface-1")])])]),
            mediaType: KagentTurnEventMapper.a2uiMIMEType,
            metadata: ["mimeType": .string(KagentTurnEventMapper.a2uiMIMEType)]
        ))
        let messages = KagentTurnEventMapper.a2uiMessages(in: part)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(
            KagentTurnEventMapper.surfaceID(in: messages[0], named: KagentTurnEventMapper.createSurfaceKey),
            "surface-1"
        )
    }

    // MARK: - Stored transcripts

    func test_entries_ordersUserMessagesThenTheReplyAndNamesARunningTask() throws {
        let task = A2ATask(
            id: "t1", contextID: "c1",
            status: A2ATaskStatus(state: .working, message: nil, timestamp: Date(timeIntervalSince1970: 200)),
            artifacts: [
                A2AArtifact(
                    artifactID: "art-1", name: "Reply", description: "",
                    parts: [.text(A2ATextPart(text: "The reply", mediaType: "text/plain", metadata: [:]))],
                    metadata: [:], extensions: []
                ),
            ],
            history: [
                A2AMessage(
                    messageID: "m1", contextID: "c1", taskID: "", role: .user,
                    parts: [.text(A2ATextPart(text: "Hello", mediaType: "text/plain", metadata: [:]))],
                    metadata: [KagentTurnEventMapper.timelinePositionKey: .string("1970-01-01T00:03:20Z")],
                    extensions: [], referenceTaskIDs: []
                ),
            ],
            metadata: [:]
        )
        let entries = KagentTurnEventMapper.entries(for: task)
        XCTAssertEqual(
            entries.first,
            .message(id: "m1", role: .user, text: "Hello", sentAt: Date(timeIntervalSince1970: 200))
        )
        XCTAssertTrue(entries.contains { entry in
            guard case .message(let id, .agent, let text, _, _) = entry else { return false }
            return id == "art-1" && text == "The reply"
        })
        XCTAssertEqual(entries.last, .turnRunning(taskID: "t1"))
    }

    func test_entries_stampsTheTurnUsageOnTheLastAgentText() throws {
        let task = A2ATask(
            id: "t1", contextID: "c1",
            status: A2ATaskStatus(state: .completed, message: nil, timestamp: Date(timeIntervalSince1970: 300)),
            artifacts: [
                A2AArtifact(
                    artifactID: "art-1", name: "Reply", description: "",
                    parts: [.text(A2ATextPart(text: "Done", mediaType: "text/plain", metadata: [:]))],
                    metadata: [:], extensions: []
                ),
            ],
            history: [],
            metadata: [
                KagentTurnEventMapper.taskUsageKey: .object([
                    "inputTokens": .number(2), "outputTokens": .number(3), "totalTokens": .number(5),
                ]),
                KagentTurnEventMapper.taskCreatedAtKey: .string("2025-10-28T10:25:00.000Z"),
            ]
        )
        let entries = KagentTurnEventMapper.entries(for: task)
        guard case .message(_, .agent, _, _, let usage)? = entries.last else {
            return XCTFail("Expected the last entry to carry the usage, got \(entries)")
        }
        XCTAssertEqual(usage?.totalTokens, 5)
    }

    func test_entries_reportsATerminalTurnThatIsNotCompletedAsEnded() {
        let task = A2ATask(
            id: "t1", contextID: "c1",
            status: A2ATaskStatus(state: .failed, message: nil, timestamp: nil),
            artifacts: [], history: [], metadata: [:]
        )
        let entries = KagentTurnEventMapper.entries(for: task)
        XCTAssertEqual(entries.last, .turnEnded(id: "t1/end", state: .failed))
    }

    // MARK: - Constants

    func test_constants_nameTheExtensionKeysAndTypes() {
        XCTAssertEqual(KagentTurnEventMapper.partTypeKey, "kagent.dev/a2a/part-type")
        XCTAssertEqual(KagentTurnEventMapper.timelinePositionKey, "kagent.dev/a2a/timeline-position")
        XCTAssertEqual(KagentTurnEventMapper.taskCreatedAtKey, "kagent.dev/a2a/task-created-at")
        XCTAssertEqual(KagentTurnEventMapper.taskUsageKey, "https://kagent.dev/extensions/usage/v1")
        XCTAssertEqual(KagentTurnEventMapper.artifactUsageKey, "kagent.dev/a2a/usage")
        XCTAssertEqual(KagentTurnEventMapper.thoughtKey, "kagent.dev/a2a/thought")
        XCTAssertEqual(KagentTurnEventMapper.humanInputExtensionURI, "https://kagent.dev/extensions/hitl/v1")
        XCTAssertEqual(KagentTurnEventMapper.askUserRequestType, "ask_user_request")
        XCTAssertEqual(KagentTurnEventMapper.askUserResponseType, "ask_user_response")
        XCTAssertEqual(KagentTurnEventMapper.askUserToolName, "ask_user")
        XCTAssertEqual(KagentTurnEventMapper.a2uiExtensionURI, "https://a2ui.org/a2a-extension/a2ui/v1.0")
        XCTAssertEqual(KagentTurnEventMapper.maximumToolPayloadBytes, 32_768)
    }
}