//
//  MockCloudSyncManager+ConversationMetadata.swift
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

extension MockCloudSyncManager {
    func loadConversationTombstonesFromCloud() throws -> [ConversationTombstone] {
        if let loadError { throw loadError }
        try requireCloudAvailable()
        return cloudTombstones
    }

    func saveConversationTombstonesToCloud(_ tombstones: [ConversationTombstone]) throws {
        if let syncError { throw syncError }
        try requireCloudAvailable()
        cloudTombstones = tombstones
    }

    func loadConversationDeleteAllMarkerFromCloud() throws -> ConversationDeleteAllMarker? {
        if let loadError { throw loadError }
        try requireCloudAvailable()
        return cloudDeleteAllMarker
    }

    func saveConversationDeleteAllMarkerToCloud(_ marker: ConversationDeleteAllMarker) throws {
        if let syncError { throw syncError }
        try requireCloudAvailable()
        cloudDeleteAllMarker = marker
    }
}
