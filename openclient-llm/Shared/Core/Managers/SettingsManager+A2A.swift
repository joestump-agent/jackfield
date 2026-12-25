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
        guard let data = defaults.data(forKey: Keys.a2aAgents),
              let agents = try? JSONDecoder().decode([A2AAgentRecord].self, from: data) else {
            return []
        }
        return agents
    }

    func setA2AAgents(_ agents: [A2AAgentRecord]) {
        guard let data = try? JSONEncoder().encode(agents) else { return }
        defaults.set(data, forKey: Keys.a2aAgents)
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
        guard let data = defaults.data(forKey: Keys.a2aAgentOAuthKey(agentID: agentID)) else { return nil }
        return try? JSONDecoder().decode(A2AAgentOAuthMetadata.self, from: data)
    }

    func setA2AAgentOAuthMetadata(_ metadata: A2AAgentOAuthMetadata?, agentID: String) {
        let key = Keys.a2aAgentOAuthKey(agentID: agentID)
        guard let metadata else {
            defaults.removeObject(forKey: key)
            return
        }
        guard let data = try? JSONEncoder().encode(metadata) else { return }
        defaults.set(data, forKey: key)
    }
}
