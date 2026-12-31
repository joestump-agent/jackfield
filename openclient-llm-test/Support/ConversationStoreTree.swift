//
//  ConversationStoreTree.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The files of a conversation store by relative path, without its recovery copies. Empty folders
/// are left out: no reader of the store tells an empty folder from a missing one.
enum ConversationStoreTree {
    static func files(at root: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path)
            where !path.hasPrefix("ConversationRecovery") {
            let url = root.appendingPathComponent(path)
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            files[path] = try Data(contentsOf: url)
        }
        return files
    }
}
