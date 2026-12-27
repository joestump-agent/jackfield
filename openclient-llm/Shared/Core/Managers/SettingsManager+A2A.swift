//
//  SettingsManager+A2A.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

extension SettingsManager {
    func getA2AAgents() -> [A2AAgentRecord] {
        guard case .found(let agents) = readA2AAgents() else { return [] }
        return agents
    }

    func readA2AAgents() -> SettingsRead<[A2AAgentRecord]> {
        readA2AValue([A2AAgentRecord].self, forKey: Keys.a2aAgents)
    }

    func setA2AAgents(_ agents: [A2AAgentRecord]) {
        _ = writeA2AAgents(agents)
    }

    @discardableResult
    func writeA2AAgents(_ agents: [A2AAgentRecord]) -> Bool {
        writeA2AValue(agents, forKey: Keys.a2aAgents)
    }

    func getA2AHostSignIns() -> [A2AHostSignIn] {
        guard let data = defaults.data(forKey: Keys.a2aHostSignIns),
              let signIns = try? JSONDecoder().decode([A2AHostSignIn].self, from: data) else {
            return []
        }
        return signIns
    }

    func setA2AHostSignIns(_ signIns: [A2AHostSignIn]) {
        guard let data = try? JSONEncoder().encode(signIns) else { return }
        defaults.set(data, forKey: Keys.a2aHostSignIns)
    }

    func getA2AAgentOAuthMetadata(agentID: String) -> A2AAgentOAuthMetadata? {
        guard case .found(let metadata) = readA2AAgentOAuthMetadata(agentID: agentID) else { return nil }
        return metadata
    }

    func readA2AAgentOAuthMetadata(agentID: String) -> SettingsRead<A2AAgentOAuthMetadata> {
        readA2AValue(A2AAgentOAuthMetadata.self, forKey: Keys.a2aAgentOAuthKey(agentID: agentID))
    }

    func setA2AAgentOAuthMetadata(_ metadata: A2AAgentOAuthMetadata?, agentID: String) {
        _ = writeA2AAgentOAuthMetadata(metadata, agentID: agentID)
    }

    @discardableResult
    func writeA2AAgentOAuthMetadata(_ metadata: A2AAgentOAuthMetadata?, agentID: String) -> Bool {
        let key = Keys.a2aAgentOAuthKey(agentID: agentID)
        guard let metadata else {
            return removeA2AValue(A2AAgentOAuthMetadata.self, forKey: key)
        }
        return writeA2AValue(metadata, forKey: key)
    }

    func getA2ACredentialProvenanceState() -> A2ACredentialProvenanceState {
        guard case .found(let state) = readA2ACredentialProvenanceState() else {
            return A2ACredentialProvenanceState()
        }
        return state
    }

    func readA2ACredentialProvenanceState() -> SettingsRead<A2ACredentialProvenanceState> {
        readA2AValue(A2ACredentialProvenanceState.self, forKey: Keys.a2aCredentialProvenance)
    }

    func setA2ACredentialProvenanceState(_ state: A2ACredentialProvenanceState) {
        _ = writeA2ACredentialProvenanceState(state)
    }

    @discardableResult
    func writeA2ACredentialProvenanceState(_ state: A2ACredentialProvenanceState) -> Bool {
        writeA2AValue(state, forKey: Keys.a2aCredentialProvenance)
    }

    /// Reads without conflating a missing key with data that cannot be decoded. In particular,
    /// callers must not treat `.corrupt` or `.failed` as an empty settings collection.
    private func readA2AValue<Value: Codable & Sendable>(
        _ type: Value.Type,
        forKey key: String
    ) -> SettingsRead<Value> {
        guard let object = defaults.object(forKey: key) else { return .notFound }
        guard let data = object as? Data else { return .corrupt }
        do {
            return .found(try JSONDecoder().decode(Value.self, from: data))
        } catch {
            return .corrupt
        }
    }

    /// Writes only when the previous value is absent or valid, then verifies the persisted value.
    /// A corrupt value is never replaced by a later save.
    private func writeA2AValue<Value: Codable & Equatable & Sendable>(
        _ value: Value,
        forKey key: String
    ) -> Bool {
        switch readA2AValue(Value.self, forKey: key) {
        case .corrupt, .failed:
            return false
        case .notFound, .found:
            break
        }
        guard let data = try? JSONEncoder().encode(value) else { return false }
        defaults.set(data, forKey: key)
        guard case .found(let stored) = readA2AValue(Value.self, forKey: key) else { return false }
        return stored == value
    }

    /// Removes metadata only after establishing that the existing value is readable and valid.
    private func removeA2AValue<Value: Codable & Sendable>(_ type: Value.Type, forKey key: String) -> Bool {
        switch readA2AValue(Value.self, forKey: key) {
        case .notFound:
            return true
        case .found:
            break
        case .corrupt, .failed:
            return false
        }
        defaults.removeObject(forKey: key)
        return defaults.object(forKey: key) == nil
    }
}
