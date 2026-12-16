//
//  SpeechAudioCache.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// Keeps synthesized clips per message so replaying a reading does not synthesize it again. An entry is only valid for
// the exact source text, model, and voice it was made with; a change to any of them discards it. The cache lives in
// memory only and holds a few recent messages.
@MainActor
final class SpeechAudioCache {
    struct Key: Equatable {
        let messageID: UUID
        let source: String
        let model: String
        let voice: String
    }

    private struct Entry {
        let key: Key
        var clips: [String: Data] = [:]
    }

    private let capacity: Int
    private var entries: [UUID: Entry] = [:]
    private var recency: [UUID] = []

    init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    var isEmpty: Bool { entries.isEmpty }

    func clip(for key: Key, segment: String) -> Data? {
        guard let entry = entries[key.messageID], entry.key == key, let data = entry.clips[segment] else { return nil }
        touch(key.messageID)
        return data
    }

    func store(_ data: Data, for key: Key, segment: String) {
        var entry = entries[key.messageID].flatMap { $0.key == key ? $0 : nil } ?? Entry(key: key)
        entry.clips[segment] = data
        entries[key.messageID] = entry
        touch(key.messageID)
        while recency.count > capacity {
            entries[recency.removeFirst()] = nil
        }
    }

    func remove(messageID: UUID) {
        entries[messageID] = nil
        recency.removeAll { $0 == messageID }
    }

    func removeAll() {
        entries.removeAll()
        recency.removeAll()
    }

    private func touch(_ messageID: UUID) {
        recency.removeAll { $0 == messageID }
        recency.append(messageID)
    }
}

// Serves clips from the cache and stores newly synthesized ones. A cancelled synthesis is not stored.
@MainActor
struct CachedSpeechSynthesis: SynthesizeSpeechUseCaseProtocol {
    let synthesis: any SynthesizeSpeechUseCaseProtocol
    let cache: SpeechAudioCache
    let key: SpeechAudioCache.Key

    // The key's model and voice are the ones this reading requested, so a mismatch here is never served from cache.
    func execute(text: String, model: String, voice: String) async throws -> Data {
        let isCacheable = model == key.model && voice == key.voice
        if isCacheable, let data = cache.clip(for: key, segment: text) {
            return data
        }
        let data = try await synthesis.execute(text: text, model: model, voice: voice)
        try Task.checkCancellation()
        if isCacheable { cache.store(data, for: key, segment: text) }
        return data
    }
}
