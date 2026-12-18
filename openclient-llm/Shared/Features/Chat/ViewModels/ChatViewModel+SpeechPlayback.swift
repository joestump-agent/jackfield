//
//  ChatViewModel+SpeechPlayback.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 08/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Modifications copyright © 2026 Joe Stump.
//

import Foundation

enum ChatSpeechPlayback: Equatable {
    case idle
    case preparing(UUID)
    case playing(UUID)
    case paused(UUID)

    var messageID: UUID? {
        switch self {
        case .idle: nil
        case .preparing(let id), .playing(let id), .paused(let id): id
        }
    }
}

extension ChatViewModel.LoadedState {
    func generatingMessageID(activeID: UUID?) -> UUID? {
        isStreaming ? (activeID ?? messages.last?.id) : nil
    }
}

extension ChatViewModel {
    struct SpeechOperation {
        let id = UUID()
        let text: String
    }

    func handleSpeechEvent(_ event: Event) {
        switch event {
        case .speakMessageTapped(let message): speakMessage(message)
        case .stopSpeakingTapped(let id): stopSpeaking(messageID: id)
        case .pauseSpeakingTapped(let id): pauseSpeaking(messageID: id)
        case .resumeSpeakingTapped(let id): resumeSpeaking(messageID: id)
        default: break
        }
    }

    func speakMessage(_ message: ChatMessage) {
        guard !isPreparingAppHandoff, case .loaded(var current) = state,
              !current.awaitingModelSelection, let model = current.ttsModelId,
              let source = current.messages.first(where: { $0.id == message.id }),
              source.role == .assistant, !source.content.isEmpty,
              current.generatingMessageID(activeID: activeAssistantMessageId) != source.id else { return }

        cancelSpeech(in: &current)
        let operation = SpeechOperation(text: source.content)
        speechOperation = operation
        current.speechPlayback = .preparing(source.id)
        state = .loaded(current)

        let voice = getChatPreferencesUseCase.getSelectedTTSVoice(forModelId: model)
        let synthesis = CachedSpeechSynthesis(
            synthesis: speechSynthesis(chatID: current.chatID),
            cache: speechAudioCache,
            key: SpeechAudioCache.Key(messageID: source.id, source: source.content, model: model, voice: voice)
        )
        let reading = ReadAloudUseCase(synthesis: synthesis, player: playAudioUseCase, model: model, voice: voice)
        speechTask = Task { [weak self, messageID = source.id] in
            do {
                try await reading.execute(text: operation.text, messageID: messageID) { [weak self] phase in
                    guard let self, speechOperation?.id == operation.id, case .loaded(var current) = state else {
                        return
                    }
                    let playback: ChatSpeechPlayback = phase == .playing ? .playing(messageID) : .preparing(messageID)
                    guard current.speechPlayback != playback, current.speechPlayback != .paused(messageID) else {
                        return
                    }
                    current.speechPlayback = playback
                    state = .loaded(current)
                }
                self?.finishSpeech(operationID: operation.id)
            } catch {
                self?.finishSpeech(operationID: operation.id, error: error)
            }
        }
    }

    private func speechSynthesis(chatID: UUID) -> any SynthesizeSpeechUseCaseProtocol {
        synthesizeSpeechUseCase ?? SynthesizeSpeechUseCase(repository: TextToSpeechRepository(
            apiClient: makeChatAPIClient(chatID: chatID), settingsManager: settingsManager
        ))
    }

    func stopSpeaking(messageID: UUID? = nil) {
        guard speechOperation != nil, case .loaded(var current) = state,
              messageID == nil || current.speakingMessageId == messageID else { return }
        cancelSpeech(in: &current)
        state = .loaded(current)
    }

    func pauseSpeaking(messageID: UUID) {
        guard speechOperation != nil, case .loaded(var current) = state,
              current.speechPlayback == .playing(messageID), playAudioUseCase.pause() else { return }
        current.speechPlayback = .paused(messageID)
        state = .loaded(current)
    }

    // A clip that cannot resume ends the reading; its synthesized clips stay cached, so listening again is immediate.
    func resumeSpeaking(messageID: UUID) {
        guard speechOperation != nil, case .loaded(var current) = state,
              current.speechPlayback == .paused(messageID) else { return }
        if playAudioUseCase.resume() {
            current.speechPlayback = .playing(messageID)
        } else {
            cancelSpeech(in: &current)
        }
        state = .loaded(current)
    }

    func cancelSpeechIfSourceChanged(in current: inout LoadedState) {
        guard let speechOperation, let messageID = current.speakingMessageId,
              !current.messages.contains(where: {
                  $0.id == messageID && $0.role == .assistant && $0.content == speechOperation.text
              }) else { return }
        cancelSpeech(in: &current)
    }

    func cancelSpeech(in current: inout LoadedState) {
        guard speechOperation != nil else { return }
        speechOperation = nil
        speechTask?.cancel()
        speechTask = nil
        playAudioUseCase.stop()
        current.speechPlayback = .idle
    }

    private func finishSpeech(operationID: UUID, error: (any Error)? = nil) {
        guard speechOperation?.id == operationID, case .loaded(var current) = state else { return }
        speechOperation = nil
        speechTask = nil
        current.speechPlayback = .idle
        if let error, !(error is CancellationError) {
            current.errorMessage = error.localizedDescription
            state = .loaded(current)
            scheduleErrorDismiss()
        } else {
            state = .loaded(current)
        }
    }
}
