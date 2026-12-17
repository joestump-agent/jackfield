//
//  SpeechAudioCacheTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class SpeechAudioCacheTests: XCTestCase {
    private let messageID = UUID()

    func test_clip_sameKey_returnsEachStoredSegment() {
        // Given
        let sut = SpeechAudioCache()
        let key = key(source: "A. B.")

        // When
        sut.store(Data([1]), for: key, segment: "A.")
        sut.store(Data([2]), for: key, segment: "B.")

        // Then
        XCTAssertEqual(sut.clip(for: key, segment: "A."), Data([1]))
        XCTAssertEqual(sut.clip(for: key, segment: "B."), Data([2]))
    }

    func test_clip_sourceModelOrVoiceChanged_missesAndStoreReplacesEntry() {
        // Given
        let sut = SpeechAudioCache()
        let original = key(source: "Old")
        sut.store(Data([1]), for: original, segment: "Old")

        // Then
        XCTAssertNil(sut.clip(for: key(source: "New"), segment: "Old"))
        XCTAssertNil(sut.clip(for: key(source: "Old", model: "tts-hd"), segment: "Old"))
        XCTAssertNil(sut.clip(for: key(source: "Old", voice: "alloy"), segment: "Old"))

        // When
        sut.store(Data([2]), for: key(source: "Old", voice: "alloy"), segment: "Old")

        // Then
        XCTAssertNil(sut.clip(for: original, segment: "Old"))
    }

    func test_store_overCapacity_evictsLeastRecentlyUsedMessage() {
        // Given
        let sut = SpeechAudioCache(capacity: 2)
        let first = key(messageID: UUID(), source: "1")
        let second = key(messageID: UUID(), source: "2")
        let third = key(messageID: UUID(), source: "3")
        sut.store(Data([1]), for: first, segment: "1")
        sut.store(Data([2]), for: second, segment: "2")
        XCTAssertNotNil(sut.clip(for: first, segment: "1"))

        // When
        sut.store(Data([3]), for: third, segment: "3")

        // Then
        XCTAssertNotNil(sut.clip(for: first, segment: "1"))
        XCTAssertNil(sut.clip(for: second, segment: "2"))
        XCTAssertNotNil(sut.clip(for: third, segment: "3"))
    }

    func test_removeAndRemoveAll_discardEntries() {
        // Given
        let sut = SpeechAudioCache()
        let removed = key(source: "A")
        sut.store(Data([1]), for: removed, segment: "A")
        sut.store(Data([2]), for: key(messageID: UUID(), source: "B"), segment: "B")

        // When
        sut.remove(messageID: messageID)

        // Then
        XCTAssertNil(sut.clip(for: removed, segment: "A"))
        XCTAssertFalse(sut.isEmpty)

        // When
        sut.removeAll()

        // Then
        XCTAssertTrue(sut.isEmpty)
    }

    func test_cachedSynthesis_secondRequest_servesCacheWithoutCallingProvider() async throws {
        // Given
        let provider = MockSynthesizeSpeechUseCase()
        provider.executeHandler = { Data($0.utf8) }
        let sut = CachedSpeechSynthesis(synthesis: provider, cache: SpeechAudioCache(), key: key(source: "Hello"))

        // When
        let first = try await sut.execute(text: "Hello", model: "tts", voice: "nova")
        let second = try await sut.execute(text: "Hello", model: "tts", voice: "nova")

        // Then
        XCTAssertEqual(first, second)
        XCTAssertEqual(provider.texts, ["Hello"])
    }

    private func key(
        messageID: UUID? = nil, source: String, model: String = "tts", voice: String = "nova"
    ) -> SpeechAudioCache.Key {
        SpeechAudioCache.Key(messageID: messageID ?? self.messageID, source: source, model: model, voice: voice)
    }
}
