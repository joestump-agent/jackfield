//
//  MemoryCloudTestDevice.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// One device that talks to `MockLiteLLMMemoryServer` as a given LiteLLM user.
@MainActor
struct MemoryCloudTestDevice {
    let documentsURL: URL
    let settings: MockSettingsManager
    let cloud: MemoryCloudSyncManager
    let manager: MemoryManager

    init(host: String, user: String = "user", documentsURL existingURL: URL? = nil) throws {
        documentsURL = existingURL
            ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: documentsURL, withIntermediateDirectories: true)
        settings = MockSettingsManager()
        settings.isCloudSyncEnabled = false
        settings.memoryCloudSyncEnabled = true
        settings.memoryCloudNamespace = "home"
        settings.mcpAuthorizationScope = user
        let client = APIClient(
            session: MockLiteLLMMemoryURLProtocol.makeSession(), serverBaseURL: "https://\(host)", apiKey: "sk-\(user)"
        )
        cloud = MemoryCloudSyncManager(settingsManager: settings, client: client)
        manager = MemoryManager(
            settingsManager: settings,
            cloudSyncManager: MockCloudSyncManager(),
            memoryCloudSyncManager: cloud,
            documentsURL: documentsURL,
            userDefaults: try XCTUnwrap(UserDefaults(suiteName: "MemoryCloudTestDevice.\(UUID().uuidString)"))
        )
    }
}
