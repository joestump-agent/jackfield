//
//  ModelsViewModelTTSTests.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 02/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Observation
import XCTest
@testable import openclient_llm

@MainActor
final class ModelsViewModelTTSTests: XCTestCase {
    // MARK: - Properties

    private var sut: ModelsViewModel!
    private var mockFetchModels: MockFetchModelsUseCase!
    private var mockSettingsManager: MockSettingsManager!
    private var mockSynthesizeSpeech: MockSynthesizeSpeechUseCase!
    private var mockPlayAudio: MockPlayAudioUseCase!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()

        mockFetchModels = MockFetchModelsUseCase()
        mockSettingsManager = MockSettingsManager()
        mockSynthesizeSpeech = MockSynthesizeSpeechUseCase()
        mockPlayAudio = MockPlayAudioUseCase()
        sut = ModelsViewModel(
            fetchModelsUseCase: mockFetchModels,
            settingsManager: mockSettingsManager,
            synthesizeSpeechUseCase: mockSynthesizeSpeech,
            playAudioUseCase: mockPlayAudio
        )
    }

    override func tearDown() async throws {
        sut = nil
        mockFetchModels = nil
        mockSettingsManager = nil
        mockSynthesizeSpeech = nil
        mockPlayAudio = nil

        try await super.tearDown()
    }

    // MARK: - Tests — ttsModelTapped

    func test_send_ttsModelTapped_updatesSelectedTTSModelId() async throws {
        // Given
        let ttsModel = LLMModel(id: "tts-1", mode: .audioSpeech)
        mockFetchModels.result = .success([LLMModel(id: "gpt-4"), ttsModel])

        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.ttsModelTapped(ttsModel))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSModelId, "tts-1")
    }

    func test_send_ttsModelTapped_doesNotAffectChatModelId() async throws {
        // Given
        let chatModel = LLMModel(id: "gpt-4")
        let ttsModel = LLMModel(id: "tts-1", mode: .audioSpeech)
        mockFetchModels.result = .success([chatModel, ttsModel])
        mockSettingsManager.selectedModelId = "gpt-4"

        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.ttsModelTapped(ttsModel))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSModelId, "tts-1")
        XCTAssertEqual(loadedState.selectedModelId, "gpt-4")
    }

    func test_send_ttsModelTapped_persistsViaSvettingsManager() async throws {
        // Given
        let ttsModel = LLMModel(id: "tts-2", mode: .audioSpeech)
        mockFetchModels.result = .success([ttsModel])

        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.ttsModelTapped(ttsModel))

        // Then
        XCTAssertEqual(mockSettingsManager.selectedTTSModelId, "tts-2")
    }

    func test_send_modelTapped_doesNotAffectTTSModelId() async throws {
        // Given
        let chatModel = LLMModel(id: "gpt-4")
        let ttsModel = LLMModel(id: "tts-1", mode: .audioSpeech)
        mockFetchModels.result = .success([chatModel, ttsModel])
        mockSettingsManager.selectedTTSModelId = "tts-1"

        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.modelTapped(chatModel))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedModelId, "gpt-4")
        XCTAssertEqual(loadedState.selectedTTSModelId, "tts-1")
    }

    // MARK: - Tests — voiceSelected

    func test_send_voiceSelected_updatesStateAndPersists() async throws {
        // Given
        let ttsModel = LLMModel(id: "tts-1", mode: .audioSpeech)
        mockFetchModels.result = .success([ttsModel])

        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.voiceSelected("nova", forModelId: "tts-1"))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSVoices["tts-1"], "nova")
        XCTAssertEqual(mockSettingsManager.ttsVoices["tts-1"], "nova")
    }

    func test_send_paddedCustomVoice_selectsAndPersistsTrimmedId() {
        // Given
        sut = ModelsViewModel(
            state: .loaded(.init()),
            fetchModelsUseCase: mockFetchModels,
            settingsManager: mockSettingsManager,
            synthesizeSpeechUseCase: mockSynthesizeSpeech,
            playAudioUseCase: mockPlayAudio
        )

        // When
        sut.send(.voiceSelected(" \tStudio Voice-7\n", forModelId: "tts-1"))

        // Then
        guard case .loaded(let loadedState) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertEqual(loadedState.selectedTTSVoices["tts-1"], "Studio Voice-7")
        XCTAssertEqual(mockSettingsManager.ttsVoices["tts-1"], "Studio Voice-7")
    }

    func test_send_blankCustomVoice_preservesPreviousSelection() {
        // Given
        let voices = ["tts-1": "nova"]
        mockSettingsManager.ttsVoices = voices
        sut = ModelsViewModel(
            state: .loaded(.init(selectedTTSVoices: voices)),
            fetchModelsUseCase: mockFetchModels,
            settingsManager: mockSettingsManager
        )

        // When
        sut.send(.voiceSelected(" \t\n", forModelId: "tts-1"))
        sut.send(.voiceSelected("", forModelId: "tts-1"))

        // Then
        guard case .loaded(let loadedState) = sut.state else { return XCTFail("Expected loaded state") }
        XCTAssertEqual(loadedState.selectedTTSVoices, voices)
        XCTAssertEqual(mockSettingsManager.ttsVoices, voices)
    }

    // MARK: - Tests — loaded state population

    func test_send_viewAppearedWithSingleTTSModel_selectsAndPersistsModel() async {
        // Given
        mockFetchModels.result = .success([
            LLMModel(id: "gpt-4"),
            LLMModel(id: "tts-1", mode: .audioSpeech)
        ])
        let loaded = expectation(description: "Models loaded")

        // When
        sut.send(.viewAppeared)
        withObservationTracking {
            _ = sut.state
        } onChange: {
            loaded.fulfill()
        }
        await fulfillment(of: [loaded], timeout: 1)

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSModelId, "tts-1")
        XCTAssertEqual(mockSettingsManager.selectedTTSModelId, "tts-1")
    }

    func test_refreshAsync_withoutTTSSelection_selectsAndPersistsFirstTTSModel() async {
        // Given
        mockFetchModels.result = .success([
            LLMModel(id: "gpt-4"),
            LLMModel(id: "tts-1", mode: .audioSpeech),
            LLMModel(id: "tts-2", mode: .audioSpeech)
        ])
        sut = ModelsViewModel(
            state: .loaded(.init()),
            fetchModelsUseCase: mockFetchModels,
            settingsManager: mockSettingsManager,
            synthesizeSpeechUseCase: mockSynthesizeSpeech,
            playAudioUseCase: mockPlayAudio
        )

        // When
        await sut.refreshAsync()

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSModelId, "tts-1")
        XCTAssertEqual(mockSettingsManager.selectedTTSModelId, "tts-1")
    }

    func test_refreshAsync_withSavedTTSSelection_preservesSelection() async {
        // Given
        mockFetchModels.result = .success([
            LLMModel(id: "tts-1", mode: .audioSpeech),
            LLMModel(id: "tts-2", mode: .audioSpeech)
        ])
        mockSettingsManager.selectedTTSModelId = "tts-2"
        sut = ModelsViewModel(
            state: .loaded(.init()),
            fetchModelsUseCase: mockFetchModels,
            settingsManager: mockSettingsManager,
            synthesizeSpeechUseCase: mockSynthesizeSpeech,
            playAudioUseCase: mockPlayAudio
        )

        // When
        await sut.refreshAsync()

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSModelId, "tts-2")
        XCTAssertEqual(mockSettingsManager.selectedTTSModelId, "tts-2")
    }

    func test_refreshAsync_withUnavailableTTSSelection_selectsOnlyTTSModel() async {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "tts-1", mode: .audioSpeech)])
        mockSettingsManager.selectedTTSModelId = "removed-tts"
        sut = ModelsViewModel(
            state: .loaded(.init()),
            fetchModelsUseCase: mockFetchModels,
            settingsManager: mockSettingsManager,
            synthesizeSpeechUseCase: mockSynthesizeSpeech,
            playAudioUseCase: mockPlayAudio
        )

        // When
        await sut.refreshAsync()

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSModelId, "tts-1")
        XCTAssertEqual(mockSettingsManager.selectedTTSModelId, "tts-1")
    }

    func test_refreshAsync_withoutTTSModels_leavesSelectionEmpty() async {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "gpt-4")])
        sut = ModelsViewModel(
            state: .loaded(.init()),
            fetchModelsUseCase: mockFetchModels,
            settingsManager: mockSettingsManager,
            synthesizeSpeechUseCase: mockSynthesizeSpeech,
            playAudioUseCase: mockPlayAudio
        )

        // When
        await sut.refreshAsync()

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertNil(loadedState.selectedTTSModelId)
        XCTAssertNil(mockSettingsManager.selectedTTSModelId)
    }

    func test_viewAppeared_populatesSelectedTTSModelIdFromSettings() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "tts-1", mode: .audioSpeech)])
        mockSettingsManager.selectedTTSModelId = "tts-1"

        // When
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSModelId, "tts-1")
    }

    func test_viewAppeared_populatesTTSVoicesFromSettings() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "tts-1", mode: .audioSpeech)])
        mockSettingsManager.ttsVoices["tts-1"] = "shimmer"

        // When
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // Then
        guard case .loaded(let loadedState) = sut.state else {
            XCTFail("Expected loaded state")
            return
        }
        XCTAssertEqual(loadedState.selectedTTSVoices["tts-1"], "shimmer")
    }

    // MARK: - Tests — voice preview

    func test_send_voiceSelected_synthesizesAndPlaysPreview() async throws {
        // Given
        let ttsModel = LLMModel(id: "tts-1", mode: .audioSpeech)
        mockFetchModels.result = .success([ttsModel])
        mockSynthesizeSpeech.executeHandler = { _ in Data([1, 2, 3]) }
        let previewPlayed = expectation(description: "Preview played")
        mockPlayAudio.playHandler = { _, onStarted in
            onStarted()
            previewPlayed.fulfill()
        }
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.voiceSelected("nova", forModelId: "tts-1"))
        await fulfillment(of: [previewPlayed], timeout: 1)

        // Then
        XCTAssertEqual(mockSynthesizeSpeech.texts, [ModelsViewModel.voicePreviewText])
        XCTAssertEqual(mockSynthesizeSpeech.lastVoice, "nova")
        XCTAssertEqual(mockSynthesizeSpeech.lastModel, "tts-1")
        XCTAssertEqual(mockPlayAudio.playedData, [Data([1, 2, 3])])
    }

    func test_send_voiceSelectedTwice_playsPreviewForLatestVoice() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "tts-1", mode: .audioSpeech)])
        let firstPlayed = expectation(description: "First preview played")
        mockPlayAudio.playHandler = { _, onStarted in
            onStarted()
            firstPlayed.fulfill()
        }
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.voiceSelected("nova", forModelId: "tts-1"))
        await fulfillment(of: [firstPlayed], timeout: 1)
        let secondPlayed = expectation(description: "Second preview played")
        mockPlayAudio.playHandler = { _, onStarted in
            onStarted()
            secondPlayed.fulfill()
        }
        sut.send(.voiceSelected("shimmer", forModelId: "tts-1"))
        await fulfillment(of: [secondPlayed], timeout: 1)

        // Then
        XCTAssertEqual(mockPlayAudio.playedData.count, 2)
        XCTAssertEqual(mockSynthesizeSpeech.lastVoice, "shimmer")
    }

    func test_send_voiceSelected_tracksPreviewPlaybackState() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "tts-1", mode: .audioSpeech)])
        let playbackGate = TestAsyncGate()
        mockPlayAudio.playHandler = { _, onStarted in
            onStarted()
            await playbackGate.wait()
        }
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.voiceSelected("nova", forModelId: "tts-1"))
        try await Task.sleep(for: .milliseconds(100))

        // Then
        XCTAssertTrue(sut.isPlayingVoicePreview)
        await playbackGate.open()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(sut.isPlayingVoicePreview)
    }

    func test_send_voiceSelectedTwice_replacedPreviewKeepsIndicatorForLatestVoice() async throws {
        // Given
        mockFetchModels.result = .success([LLMModel(id: "tts-1", mode: .audioSpeech)])
        let firstGate = TestAsyncGate()
        let secondGate = TestAsyncGate()
        mockPlayAudio.playHandler = { _, onStarted in
            onStarted()
            if self.mockPlayAudio.playedData.count == 1 {
                await firstGate.wait()
            } else {
                await secondGate.wait()
            }
        }
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.voiceSelected("nova", forModelId: "tts-1"))
        try await Task.sleep(for: .milliseconds(100))
        sut.send(.voiceSelected("shimmer", forModelId: "tts-1"))
        try await Task.sleep(for: .milliseconds(100))
        await firstGate.open()
        try await Task.sleep(for: .milliseconds(100))

        // Then
        XCTAssertTrue(sut.isPlayingVoicePreview)
        await secondGate.open()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(sut.isPlayingVoicePreview)
    }

    func test_send_voiceSelected_tracksPreviewModel() async throws {
        // Given
        mockFetchModels.result = .success([
            LLMModel(id: "tts-1", mode: .audioSpeech),
            LLMModel(id: "tts-2", mode: .audioSpeech),
        ])
        sut.send(.viewAppeared)
        try await Task.sleep(for: .milliseconds(100))

        // When
        sut.send(.voiceSelected("nova", forModelId: "tts-1"))
        try await Task.sleep(for: .milliseconds(100))

        // Then
        XCTAssertEqual(sut.voicePreviewModelId, "tts-1")
    }
}
