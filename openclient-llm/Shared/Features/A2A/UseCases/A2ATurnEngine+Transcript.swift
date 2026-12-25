//
//  A2ATurnEngine+Transcript.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension A2ATurnEngine {
    // MARK: - Stream events

    /// Adds what one event of the current turn brought to the transcript.
    func apply(_ event: KagentTurnEvent) {
        switch event {
        case .taskStarted(let id, _):
            taskID = id
        case .stateChanged:
            break
        case .statusTimestamp(let date):
            noteActivity(at: date)
        case .textAppended, .textReplaced:
            applyText(event)
        case .thoughtAppended(let id, let text):
            let blockID = scopedBlockID(id)
            if case .thought(_, let existing)? = blocks.last(where: { $0.id == blockID }) {
                setThought(id: blockID, text: existing + text)
            } else {
                setThought(id: blockID, text: text)
            }
        case .thoughtReplaced(let id, let text):
            setThought(id: scopedBlockID(id), text: text)
        case .toolCall(let activity), .toolResult(let activity):
            mergeTool(activity)
        case .a2ui(let batch):
            applyA2UI(batch)
        case .questionAsked(let request):
            ask(request)
        case .usageReported(let usage):
            turnUsage = usage
        case .finished(let state):
            turnOutcome = state
        case .failed(let error):
            turnFailure = error
        }
    }

    /// Adds text to the row it belongs to: what the agent said, or what it thought. A thought goes
    /// by an id of its own, beside the reply, and grows as the stream carries more of it.
    private func applyText(_ event: KagentTurnEvent) {
        switch event {
        case .textAppended(let id, let text):
            let blockID = scopedBlockID(id)
            if id.hasSuffix("/thought") {
                if case .thought(_, let existing)? = blocks.last(where: { $0.id == blockID }) {
                    setThought(id: blockID, text: existing + text)
                } else {
                    setThought(id: blockID, text: text)
                }
            } else if case .agentText(_, let existing, _, _, _)? = blocks.last(where: { $0.id == blockID }) {
                setAgentText(id: blockID, text: existing + text)
            } else {
                setAgentText(id: blockID, text: text)
            }
        case .textReplaced(let id, let text):
            let blockID = scopedBlockID(id)
            if id.hasSuffix("/thought") {
                setThought(id: blockID, text: text)
            } else {
                setAgentText(id: blockID, text: text)
            }
        default:
            break
        }
    }

    /// Places a part of an artifact: a file joins the reply as an image row when it holds bytes,
    /// and its data goes to the surfaces or to a tool row by what it carries.
    private func applyPart(id: String, part: A2APart) {
        switch part {
        case .text(let textPart):
            setAgentText(id: scopedBlockID(id), text: textPart.text)
        case .file(let file):
            guard case .bytes = file.content else { return }
            // A file is shown beside the reply it arrived with; the bytes join it as data.
        case .data(let dataPart):
            applyDataPart(id: id, dataPart: dataPart)
        }
    }

    /// Folds a data part into the transcript: the A2UI messages it holds go to the surfaces, and
    /// the tool call or result it carries goes to its row.
    func applyDataPart(id: String, dataPart: A2ADataPart) {
        if Self.isA2UIPart(dataPart) {
            applyA2UI(Self.a2uiBatch(id: "\(scopedBlockID(id))/a2ui", part: dataPart))
            return
        }
        if let activity = Self.toolActivity(partID: scopedBlockID(id), dataPart: dataPart) {
            mergeTool(activity)
        }
    }

    /// Places a message of the task: a direct reply or a note attached to its state.
    private func applyMessage(_ message: A2AMessage) {
        guard message.role == .agent else { return }
        let text = message.text
        guard !text.isEmpty else { return }
        let id = message.messageID.isEmpty ? UUID().uuidString : message.messageID
        setAgentText(id: scopedBlockID(id), text: text)
    }

    /// Folds a batch of A2UI messages into the chat's surfaces, and shows the surfaces it
    /// creates as a row, where the data part arrived. A batch that only changes or deletes
    /// existing surfaces moves no row, so a surface being updated keeps its place and whatever
    /// the user typed into it. A snapshot that delivers a batch the turn already brought
    /// applies nothing and repeats no row; a resumed turn rebuilt its surfaces first, so what
    /// its stream brings again is new to the store.
    func applyA2UI(_ batch: KagentA2UIBatch) {
        let turn = userMessageCount
        // A snapshot delivers a batch the turn already brought: applying it again would be a
        // second `createSurface` for a surface the store holds.
        guard !appliedA2UIBatches.contains(where: { $0.turn == turn && $0.batch == batch }) else { return }
        let failures = surfaceStore.apply(batch: batch.messages)
        appliedA2UIBatches.append(KagentA2UIAppliedBatch(turn: turn, batch: batch))
        dropSurfaces(batch.deletedSurfaceIDs)
        appendUnreadableSurfaceNotice(for: batch, failing: failures)
        // A surface whose messages did not apply is not in the store, so its row would be empty.
        let shown = batch.surfaceIDs.filter { surfaceStore.surface(id: $0) != nil }
        guard !shown.isEmpty else { return }
        if let index = blocks.lastIndex(where: { $0.id == batch.id }), case .a2ui(let row) = blocks[index] {
            // The same part rewritten with another surface: the row shows both.
            let ids = row.surfaceIDs + shown.filter { !row.surfaceIDs.contains($0) }
            blocks[index] = .a2ui(KagentA2UIBatch(id: batch.id, messages: batch.messages, surfaceIDs: ids))
        } else if !blocks.contains(where: { $0.id == batch.id }) {
            blocks.append(.a2ui(KagentA2UIBatch(id: batch.id, messages: batch.messages, surfaceIDs: shown)))
        }
    }

    /// Takes a deleted surface out of the row that showed it, and the row out once it shows
    /// nothing.
    private func dropSurfaces(_ surfaceIDs: [String]) {
        for index in blocks.indices.reversed() {
            guard case .a2ui(let row) = blocks[index] else { continue }
            let kept = row.surfaceIDs.filter { !surfaceIDs.contains($0) }
            if kept.isEmpty {
                blocks.remove(at: index)
            } else if kept != row.surfaceIDs {
                blocks[index] = .a2ui(KagentA2UIBatch(id: row.id, messages: row.messages, surfaceIDs: kept))
            }
        }
    }

    /// Says that the agent sent an interface this build could not read: a message that did not
    /// decode, or a surface the batch names that the store does not hold afterwards. A message
    /// aimed at a surface the transcript never made says nothing, as there is nothing to show
    /// for it. One notice stands for a batch, under an id of its own, so a batch delivered again
    /// does not say it twice. The reason is the server's and is never shown.
    private func appendUnreadableSurfaceNotice(for batch: KagentA2UIBatch, failing failures: [A2UIBatchError]) {
        let undecodable = failures.contains { $0.surfaceID == nil }
        let unmade = !batch.surfaceIDs.allSatisfy { surfaceStore.surface(id: $0) != nil }
        guard undecodable || unmade else { return }
        let id = "\(batch.id)/unreadable"
        guard !blocks.contains(where: { $0.id == id }) else { return }
        blocks.append(.notice(.surfaceUnreadable(id: id)))
    }

    /// Adds a notice that a turn ended in this state, which is how an unfinished run reads.
    func appendTurnEnded(_ state: KagentTurnState) {
        blocks.append(.notice(.turnEnded(id: UUID().uuidString, state: state)))
    }

    /// Adds a notice that says why something went wrong. The text is already localized.
    func appendFailure(_ message: String) {
        blocks.append(.notice(.failure(id: UUID().uuidString, message: message)))
    }

    // MARK: - Stored transcripts

    /// Replaces the transcript with what the server stored for the session. A user message the
    /// server did not date is shown as read now.
    func load(_ entries: [KagentTranscriptEntry]) {
        let loadedAt = Date()
        blocks = []
        // The transcript rebuilds its surfaces from its first A2UI message.
        resetSurfaces()
        resetQuestion()
        for (index, entry) in entries.enumerated() {
            switch entry {
            case .message:
                appendLoadedMessage(entry, loadedAt: loadedAt)
            case .thought(let id, let text):
                blocks.append(.thought(id: id, text: text))
            case .tool(let activity):
                mergeTool(activity)
            case .a2ui(let batch):
                applyA2UI(batch)
            case .turnEnded(_, let state):
                appendTurnEnded(state)
            case .questionAsked(let request):
                place(request, lastOf: entries.count, at: index)
            case .turnRunning:
                // Not a row: the chat attaches to the run, whose stream shows the rest of the reply.
                break
            }
        }
        // Nothing runs in a transcript just read, except the turn that waits for an answer.
        endOpenToolRows(before: pendingQuestion == nil ? nil : lastUserMessageIndex ?? 0)
        // As at a turn's end, a transcript with no rows writes nothing: a copy the device already
        // holds is not emptied by a load that came back bare.
        if !blocks.isEmpty { scheduleMirrorPersistence() }
    }

    /// Adds one stored message to the transcript: the user's row, or the agent's done writing.
    private func appendLoadedMessage(_ entry: KagentTranscriptEntry, loadedAt: Date) {
        guard case .message(let id, let role, let text, let sentAt, let usage) = entry else { return }
        switch role {
        case .user:
            blocks.append(.userMessage(id: id, text: text, sentAt: sentAt ?? loadedAt))
        case .agent:
            blocks.append(.agentText(id: id, text: text, isStreaming: false, sentAt: sentAt, usage: usage))
        }
    }

    /// Places a stored question: only the turn the session ends on still waits, and one the
    /// conversation went past can no longer be answered in its place.
    private func place(_ request: KagentQuestionRequest, lastOf count: Int, at index: Int) {
        if index == count - 1 {
            ask(request)
        } else {
            blocks.append(.notice(.questionUnanswered(id: "\(request.id)/unanswered")))
        }
    }

    /// Marks the calls that never got a result as over, because their turn is. `end` leaves the
    /// rows from that position on alone.
    func endOpenToolRows(before end: Int? = nil) {
        for index in blocks.indices.prefix(end ?? blocks.count) {
            guard case .tool(var row) = blocks[index], row.activity.response == nil,
                  !row.endedWithoutResult else { continue }
            row.endedWithoutResult = true
            blocks[index] = .tool(row)
        }
    }

    // MARK: - Token usage

    /// Puts the turn's usage on the last text the agent wrote in it, where the chat shows it.
    func attachTurnUsage() {
        defer { turnUsage = nil }
        guard let turnUsage else { return }
        for index in blocks.indices.reversed() {
            switch blocks[index] {
            case .userMessage:
                // The turn starts at the user's message: what is above it is another turn's.
                return
            case .agentText(let id, let text, let isStreaming, let sentAt, _):
                blocks[index] = .agentText(
                    id: id, text: text, isStreaming: isStreaming, sentAt: sentAt, usage: turnUsage
                )
                return
            case .thought, .tool, .a2ui, .notice:
                continue
            }
        }
    }

    // MARK: - Private

    func setAgentText(id: String, text: String) {
        // Only the row being written streams: the one before it is done once another starts.
        if let previous = streamingBlockID, previous != id,
           let index = blocks.lastIndex(where: { $0.id == previous }),
           case .agentText(_, let finished, true, let sentAt, let usage) = blocks[index] {
            blocks[index] = .agentText(id: previous, text: finished, isStreaming: false, sentAt: sentAt, usage: usage)
        }
        let block = KagentChatBlock.agentText(id: id, text: text, isStreaming: true)
        if let index = blocks.lastIndex(where: { $0.id == id }) {
            blocks[index] = block
        } else {
            blocks.append(block)
        }
        streamingBlockID = id
    }

    private func setThought(id: String, text: String) {
        if let index = blocks.lastIndex(where: { $0.id == id }) {
            blocks[index] = .thought(id: id, text: text)
        } else {
            blocks.append(.thought(id: id, text: text))
        }
    }

    /// Places a tool call or its result. A result joins the call it answers when the agent
    /// correlated them; an uncorrelated result is a row of its own.
    private func mergeTool(_ activity: KagentToolActivity) {
        // A call or a result already placed is the same one delivered again: a task snapshot
        // repeats what its stream brought, and a resumed turn repeats the turn before it.
        if let index = toolRowIndex(where: { $0.id == activity.id || $0.resultID == activity.id }),
           case .tool(var row) = blocks[index] {
            if activity.response == nil {
                row.activity.arguments = activity.arguments
            } else {
                row.activity.response = activity.response
            }
            blocks[index] = .tool(row)
            return
        }
        let key = activity.pairingKey
        // A call whose turn is over waits for nothing: what comes later is another call's.
        let waitingRow = toolRowIndex {
            $0.activity.pairingKey == key && $0.activity.response == nil && !$0.endedWithoutResult
        }
        if activity.response != nil {
            guard let index = waitingRow, case .tool(var row) = blocks[index] else {
                blocks.append(.tool(KagentChatToolRow(id: activity.id, activity: activity)))
                return
            }
            row.activity.response = activity.response
            row.resultID = activity.id
            blocks[index] = .tool(row)
            return
        }
        // A call for a row still waiting for its result is the same call delivered again.
        if let index = waitingRow, case .tool(var row) = blocks[index] {
            row.activity.arguments = activity.arguments
            blocks[index] = .tool(row)
            return
        }
        blocks.append(.tool(KagentChatToolRow(id: activity.id, activity: activity)))
    }

    /// How many turns the transcript holds, which is the turn a batch arrives in and the one
    /// a dropped reply belongs to.
    var userMessageCount: Int {
        blocks.reduce(0) { count, block in
            if case .userMessage = block { return count + 1 }
            return count
        }
    }

    /// Where the last turn starts.
    private var lastUserMessageIndex: Int? {
        blocks.lastIndex { block in
            if case .userMessage = block { return true }
            return false
        }
    }

    /// The last tool row that matches.
    private func toolRowIndex(where matches: (KagentChatToolRow) -> Bool) -> Int? {
        blocks.lastIndex { block in
            if case .tool(let row) = block { return matches(row) }
            return false
        }
    }
}

// MARK: - Questions

/// The questions an agent asks with its `ask_user` tool. The turn that asks is parked on the
/// server and its stream has ended, so a question can wait for as long as the session exists.
/// The questions of one request are asked one at a time and answered together.
extension A2ATurnEngine {
    /// The question on screen: the first one of the waiting request without an answer.
    var currentQuestion: UserQuestion? {
        guard let request = pendingQuestion, questionAnswers.count < request.questions.count else { return nil }
        let index = questionAnswers.count
        let question = request.questions[index]
        return UserQuestion(
            id: KagentChatBlockView.uuid(for: "\(request.id)/\(index)"),
            toolCallId: request.id,
            toolName: Self.askUserToolName,
            content: UserQuestionContent(
                prompt: question.prompt,
                choices: question.choices,
                // The agent takes any text as an answer, whatever choices it offered.
                allowsFreeText: true,
                allowsMultipleChoices: question.allowsMultiple
            )
        )
    }

    /// Where the question on screen stands among those of its request, when there are several.
    var questionProgress: (number: Int, count: Int)? {
        guard let request = pendingQuestion, request.questions.count > 1 else { return nil }
        return (min(questionAnswers.count + 1, request.questions.count), request.questions.count)
    }

    /// The name of the tool that asks, which the chat itself answers.
    static let askUserToolName = "ask_user"

    // MARK: - Turn

    /// Takes the questions a turn asked. They are answered once the turn's stream has ended.
    func ask(_ request: KagentQuestionRequest) {
        pendingQuestion = request
        questionAnswers = []
        isQuestionPresented = false
    }

    func resetQuestion() {
        pendingQuestion = nil
        questionAnswers = []
        isQuestionPresented = false
    }

    /// Stops the run of a turn that waits for an answer, which no stream is open for.
    func stopWaitingForAnswer() {
        guard isWaitingForAnswer, let request = pendingQuestion else { return }
        resetQuestion()
        endOpenToolRows()
        appendTurnEnded(.cancelled)
        let taskID = request.taskID
        let sessionID = session?.id ?? agentContextID ?? ""
        let agentID = agentID
        let generation = turnGeneration
        Task { [weak self] in
            do {
                guard let self else { return }
                if let a2aRepository = self.a2aRepository {
                    _ = A2ATask.kagentState(from: try await a2aRepository.cancelTask(id: taskID).status.state)
                } else {
                    let repository = try await self.activeRepository()
                    _ = try await repository.cancelTurn(
                        sessionID: sessionID, agentID: agentID, taskID: taskID
                    )
                }
            } catch KagentError.notFound, KagentError.failedPrecondition {
                // The run had already ended: there is nothing left to stop.
            } catch {
                guard let self, self.turnGeneration == generation else { return }
                self.appendFailure(String(localized: "The agent may still be running on the server."))
            }
        }
    }

    // MARK: - Private

    /// Keeps the answer to the question on screen, and sends them all once the last is in. A
    /// session that refuses messages is not sent an answer either, as the composer sends it nothing.
    func record(_ answer: KagentQuestionAnswer) {
        guard isWaitingForAnswer, let request = pendingQuestion, currentQuestion != nil,
              !sessionRefusesMessages else { return }
        questionAnswers.append(answer)
        guard questionAnswers.count == request.questions.count else { return }
        let answers = questionAnswers
        resetQuestion()
        beginTurn()
        blocks.append(
            .userMessage(id: UUID().uuidString, text: KagentQuestionAnswer.text(answers), sentAt: Date())
        )
        let generation = turnGeneration
        let agentID = agentID
        let sessionID = session?.id ?? agentContextID ?? ""
        turnTask = Task { [weak self] in
            guard let self else { return }
            do {
                let turn: KagentTurnStream
                if let a2aRepository = self.a2aRepository {
                    var metadata = A2ATurnEngine.a2uiRendererMetadata()
                    for (key, value) in KagentTurnEventMapper.answerMetadata(
                        requestID: request.id, answers: answers.map(\.values)
                    ) {
                        metadata[key] = value
                    }
                    let message = A2AMessage(
                        messageID: UUID().uuidString, contextID: sessionID, taskID: request.taskID,
                        text: KagentQuestionAnswer.text(answers),
                        metadata: metadata, extensions: [KagentTurnEventMapper.humanInputExtensionURI]
                    )
                    turn = try await A2ATask.kagentTurnStream(from: a2aRepository.startTurn(A2ASendRequest(message)))
                } else {
                    let repository = try await self.activeRepository()
                    turn = try await repository.answerQuestion(
                        sessionID: sessionID, agentID: agentID, request: request, answers: answers
                    )
                }
                guard self.turnGeneration == generation else {
                    turn.cancel()
                    return
                }
                let continuation = self.turnContinuation ?? Self.makeContinuation()
                self.turnContinuation = continuation
                await self.follow(turn, for: generation, into: continuation)
            } catch {
                self.turnDidEnd(for: generation, failingWith: error)
            }
        }
    }

    /// The message that answers a request: the answers as prose, and the structured answers in
    /// the message's metadata, one entry per question in the request's order.
    private func makeAnswerSendRequest(
        request: KagentQuestionRequest, answers: [KagentQuestionAnswer], contextID: String
    ) -> A2ASendRequest {
        var metadata: [String: A2AJSONValue] = Self.a2uiRendererMetadata()
        metadata["askUserResponse"] = .object([
            "type": .string("ask_user_response"),
            "id": .string(request.id),
            "answers": .array(answers.map { answer in
                .object(["answer": .array(answer.values.map { .string($0) })])
            })
        ])
        let message = A2AMessage(
            messageID: UUID().uuidString, contextID: contextID, taskID: request.taskID, role: .user,
            parts: [
                .text(A2ATextPart(text: KagentQuestionAnswer.text(answers), mediaType: "text/plain", metadata: [:]))
            ],
            metadata: metadata, extensions: [], referenceTaskIDs: []
        )
        return A2ASendRequest(message)
    }
}

extension A2ATurnEngine {
    /// Whether a data part is one the A2UI extension defines: its media type names the A2UI JSON.
    nonisolated static func isA2UIPart(_ dataPart: A2ADataPart) -> Bool {
        if case .string(let mimeType)? = dataPart.metadata["mimeType"] {
            return mimeType == "application/a2ui+json"
        }
        return dataPart.mediaType == "application/a2ui+json"
    }

    /// The A2UI batch a data part holds: its messages as JSON, and the surfaces they make or
    /// remove. A part whose data is not a list of messages holds no batch.
    nonisolated static func a2uiBatch(id: String, part dataPart: A2ADataPart) -> KagentA2UIBatch {
        guard let messages = optionalArray(dataPart.data) else {
            return KagentA2UIBatch(id: id, messages: [], surfaceIDs: [])
        }
        let jsonMessages = messages.prefix(256).compactMap { message -> Data? in
            guard case .object = message else { return nil }
            guard let data = try? JSONEncoder().encode(message) else { return nil }
            return data.count <= 1_048_576 ? data : nil
        }
        let created = jsonMessages.compactMap { surfaceID(in: $0, named: "createSurface") }
        let deleted = jsonMessages.compactMap { surfaceID(in: $0, named: "deleteSurface") }
        return KagentA2UIBatch(id: id, messages: jsonMessages, surfaceIDs: created, deletedSurfaceIDs: deleted)
    }

    nonisolated private static func optionalArray(_ value: A2AJSONValue) -> [A2AJSONValue]? {
        guard case .array(let items) = value else { return nil }
        return items
    }

    /// The surface a message makes or removes, when it is the message `key` names and says one.
    nonisolated private static func surfaceID(in message: Data, named key: String) -> String? {
        guard let object = try? JSONDecoder().decode([String: A2AJSONValue].self, from: message),
              case .object(let changed)? = object[key],
              case .string(let id)? = changed["surfaceId"], !id.isEmpty else {
            return nil
        }
        return id
    }

    /// The tool call or result a data part carries: a JSON object naming the tool, with its
    /// arguments and, once it arrived, its response.
    nonisolated static func toolActivity(partID: String, dataPart: A2ADataPart) -> KagentToolActivity? {
        guard case .object(let fields) = dataPart.data,
              case .string(let name)? = fields["name"], !name.isEmpty else { return nil }
        let callID: String
        if case .string(let id)? = fields["id"] {
            callID = id
        } else {
            callID = ""
        }
        let arguments = jsonText(fields["args"]) ?? jsonText(fields["arguments"]) ?? ""
        if let response = fields["response"], !isJSONNull(response) {
            return KagentToolActivity(
                id: partID, callID: callID, name: name, arguments: arguments,
                response: jsonText(response) ?? "", usage: nil
            )
        }
        return KagentToolActivity(
            id: partID, callID: callID, name: name, arguments: arguments, response: nil, usage: nil
        )
    }

    nonisolated private static func jsonText(_ value: A2AJSONValue?) -> String? {
        guard let value, let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    nonisolated private static func isJSONNull(_ value: A2AJSONValue) -> Bool {
        if case .null = value { return true }
        return false
    }
}
