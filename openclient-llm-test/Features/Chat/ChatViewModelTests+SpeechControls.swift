//
//  ChatViewModelTests+SpeechControls.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

// MARK: - Read Aloud pause, resume, and cached replay

@MainActor
extension ChatViewModelTests {
    func test_send_pauseThenResumeWhilePlaying_togglesPlaybackWithoutRestarting() async {
        // Given
        let message = ChatMessage(role: .assistant, content: "Pause me")
        let synthesize = configureSpeech(messages: [message])
        let playing = holdSpeechPlayback()
        sut.send(.speakMessageTapped(message))
        let task = sut.speechTask
        await fulfillment(of: [playing.entered], timeout: 2)

        // When
        sut.send(.pauseSpeakingTapped(message.id))

        // Then
        XCTAssertEqual(try audioState().speechPlayback, .paused(message.id))
        XCTAssertTrue(try audioState().isSpeaking)
        XCTAssertEqual(mockPlayAudio.pauseCount, 1)
        XCTAssertEqual(task?.isCancelled, false)

        // When
        sut.send(.resumeSpeakingTapped(message.id))

        // Then
        XCTAssertEqual(try audioState().speechPlayback, .playing(message.id))
        XCTAssertEqual(mockPlayAudio.resumeCount, 1)
        XCTAssertEqual(mockPlayAudio.playedMessageIds, [message.id])
        XCTAssertEqual(synthesize.texts, [message.content])
        await playing.open()
        await awaitSpeechCompletion(task)
        assertSpeechIdle()
    }

    func test_send_pauseWithoutPlayingClip_keepsPlaying() async {
        // Given
        let message = ChatMessage(role: .assistant, content: "Between clips")
        configureSpeech(messages: [message])
        mockPlayAudio.pauseResult = false
        let playing = holdSpeechPlayback()
        sut.send(.speakMessageTapped(message))
        let task = sut.speechTask
        await fulfillment(of: [playing.entered], timeout: 2)

        // When
        sut.send(.pauseSpeakingTapped(message.id))

        // Then
        XCTAssertEqual(try audioState().speechPlayback, .playing(message.id))
        await playing.open()
        await awaitSpeechCompletion(task)
        assertSpeechIdle()
    }

    func test_send_pauseOrResumeForAnotherRow_isIgnored() async {
        // Given
        let message = ChatMessage(role: .assistant, content: "Mine")
        configureSpeech(messages: [message])
        let playing = holdSpeechPlayback()
        sut.send(.speakMessageTapped(message))
        let task = sut.speechTask
        await fulfillment(of: [playing.entered], timeout: 2)

        // When
        sut.send(.pauseSpeakingTapped(UUID()))
        sut.send(.resumeSpeakingTapped(message.id))

        // Then
        XCTAssertEqual(try audioState().speechPlayback, .playing(message.id))
        XCTAssertEqual(mockPlayAudio.pauseCount, 0)
        XCTAssertEqual(mockPlayAudio.resumeCount, 0)
        await playing.open()
        await awaitSpeechCompletion(task)
    }

    func test_send_resumeFails_endsReadingAndReturnsToIdle() async {
        // Given
        let message = ChatMessage(role: .assistant, content: "Lost clip")
        configureSpeech(messages: [message])
        mockPlayAudio.resumeResult = false
        let playing = holdSpeechPlayback()
        sut.send(.speakMessageTapped(message))
        let task = sut.speechTask
        await fulfillment(of: [playing.entered], timeout: 2)
        sut.send(.pauseSpeakingTapped(message.id))
        let stopsBeforeResume = mockPlayAudio.stopCount

        // When
        sut.send(.resumeSpeakingTapped(message.id))

        // Then
        assertSpeechIdle()
        XCTAssertGreaterThan(mockPlayAudio.stopCount, stopsBeforeResume)
        XCTAssertEqual(task?.isCancelled, true)
        await playing.open()
        await awaitSpeechCompletion(task)
        XCTAssertNil(try audioState().errorMessage)
    }

    func test_send_listenAgainAfterFinishing_replaysCachedAudioWithoutSynthesis() async {
        // Given
        let message = ChatMessage(role: .assistant, content: "Say it twice")
        let synthesize = configureSpeech(messages: [message])
        let audio = Data([7, 7])
        synthesize.executeHandler = { _ in audio }
        sut.send(.speakMessageTapped(message))
        await awaitSpeechCompletion(sut.speechTask)

        // When
        sut.send(.speakMessageTapped(message))
        await awaitSpeechCompletion(sut.speechTask)

        // Then
        XCTAssertEqual(synthesize.texts, [message.content])
        XCTAssertEqual(mockPlayAudio.playedData, [audio, audio])
        assertSpeechIdle()
    }

    func test_send_voiceChangedSinceLastReading_synthesizesAgain() async {
        // Given
        let message = ChatMessage(role: .assistant, content: "New voice")
        let synthesize = configureSpeech(messages: [message])
        mockGetChatPreferences.ttsVoice = "alloy"
        sut.send(.speakMessageTapped(message))
        await awaitSpeechCompletion(sut.speechTask)

        // When
        mockGetChatPreferences.ttsVoice = "nova"
        sut.send(.speakMessageTapped(message))
        await awaitSpeechCompletion(sut.speechTask)

        // Then
        XCTAssertEqual(synthesize.texts, [message.content, message.content])
        XCTAssertEqual(synthesize.lastVoice, "nova")
    }

    func test_send_regenerateSpokenAnswer_clearsCachedAudio() async throws {
        // Given
        let question = ChatMessage(role: .user, content: "Question")
        let answer = ChatMessage(role: .assistant, content: "Cached answer")
        configureSpeech(messages: [question, answer])
        mockGetChatPreferences.ttsVoice = "nova"
        sut.send(.speakMessageTapped(answer))
        await awaitSpeechCompletion(sut.speechTask)
        XCTAssertNotNil(cachedClip(for: answer))

        // When
        sut.send(.regenerateLastResponse)
        await sut.streamTask?.value

        // Then
        XCTAssertNil(cachedClip(for: answer))
        XCTAssertTrue(sut.speechAudioCache.isEmpty)
        XCTAssertEqual(try audioState().messages.last?.content, "New answer")
    }

    func test_send_changeConversation_clearsCachedAudio() async {
        // Given
        let answer = ChatMessage(role: .assistant, content: "Other chat")
        configureSpeech(messages: [answer])
        sut.send(.speakMessageTapped(answer))
        await awaitSpeechCompletion(sut.speechTask)
        XCTAssertFalse(sut.speechAudioCache.isEmpty)

        // When
        sut.send(.conversationLoaded(Conversation(modelId: "chat")))

        // Then
        XCTAssertTrue(sut.speechAudioCache.isEmpty)
    }
}

// MARK: - Helpers

private extension ChatViewModelTests {
    func holdSpeechPlayback() -> SpeechGate {
        let playing = SpeechGate("Speech playing")
        mockPlayAudio.playHandler = { _, onStarted in
            onStarted()
            await playing.wait()
        }
        return playing
    }

    func cachedClip(for message: ChatMessage) -> Data? {
        let key = SpeechAudioCache.Key(messageID: message.id, source: message.content, model: "tts-1", voice: "nova")
        return sut.speechAudioCache.clip(for: key, segment: message.content)
    }
}
