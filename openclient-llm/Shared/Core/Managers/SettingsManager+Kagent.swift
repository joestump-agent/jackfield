//
//  SettingsManager+Kagent.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension SettingsManager {
    func getKagentServerConfiguration() -> KagentServerConfiguration {
        guard let data = defaults.data(forKey: Keys.kagentServerConfiguration),
              let configuration = try? JSONDecoder().decode(KagentServerConfiguration.self, from: data) else {
            return .empty
        }
        return configuration
    }

    func setKagentServerConfiguration(_ configuration: KagentServerConfiguration) {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: Keys.kagentServerConfiguration)
    }

    func getKagentOAuthMetadata() -> KagentOAuthMetadata? {
        guard let data = defaults.data(forKey: Keys.kagentOAuthMetadata) else { return nil }
        return try? JSONDecoder().decode(KagentOAuthMetadata.self, from: data)
    }

    func setKagentOAuthMetadata(_ metadata: KagentOAuthMetadata?) {
        guard let metadata else {
            defaults.removeObject(forKey: Keys.kagentOAuthMetadata)
            return
        }
        guard let data = try? JSONEncoder().encode(metadata) else { return }
        defaults.set(data, forKey: Keys.kagentOAuthMetadata)
    }
}
