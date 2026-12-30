//
//  SessionInfoViewModelTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The info sheet's loader: which project a conversation is filed in, the card its agent
/// serves now, and how loading, failure and retry behave.
@MainActor
final class SessionInfoViewModelTests: XCTestCase {
    // MARK: - Tests — Project

    func test_load_reportsTheFoldersProject() async throws {
        // Given
        let conversationID = UUID()
        let folder = ConversationFolder(id: UUID(), name: "Research", updatedAt: .now)
        let store = SessionInfoFolderStoreDouble(snapshot: ConversationFolderSnapshot(
            folders: [folder],
            memberships: [
                ConversationFolderMembership(
                    conversationId: conversationID, folderId: folder.id, updatedAt: .now
                )
            ]
        ))
        let sut = SessionInfoViewModel(catalog: makeCatalog(), folderRepository: store)
        let info = SessionInfo(localID: conversationID, agentID: nil, agentCardURL: nil, sections: [])

        // When
        sut.load(info)
        await waitUntil { sut.organizationState != .loading }

        // Then
        guard case .loaded(let section) = sut.organizationState else {
            return XCTFail("Expected a loaded project section, got \(sut.organizationState)")
        }
        XCTAssertEqual(section.title, String(localized: "Project"))
        XCTAssertEqual(section.rows.first { $0.label == String(localized: "Project") }?.value, "Research")
        XCTAssertEqual(section.rows.first { $0.label == String(localized: "Folder ID") }?.value, folder.id.uuidString)
        XCTAssertEqual(sut.cardState, .notNeeded)
    }

    func test_load_withoutMembershipReportsUnfiled() async throws {
        // Given
        let store = SessionInfoFolderStoreDouble(snapshot: ConversationFolderSnapshot(folders: [], memberships: []))
        let sut = SessionInfoViewModel(catalog: makeCatalog(), folderRepository: store)
        let info = SessionInfo(localID: UUID(), agentID: nil, agentCardURL: nil, sections: [])

        // When
        sut.load(info)
        await waitUntil { sut.organizationState != .loading }

        // Then
        guard case .loaded(let section) = sut.organizationState else {
            return XCTFail("Expected a loaded project section, got \(sut.organizationState)")
        }
        XCTAssertEqual(section.rows.first { $0.label == String(localized: "Project") }?.value,
                       String(localized: "Unfiled"))
    }

    func test_organizationFailure_marksFailedAndRetryLoads() async throws {
        // Given
        let conversationID = UUID()
        let folder = ConversationFolder(id: UUID(), name: "Research", updatedAt: .now)
        let store = SessionInfoFolderStoreDouble(snapshot: ConversationFolderSnapshot(
            folders: [folder],
            memberships: [
                ConversationFolderMembership(
                    conversationId: conversationID, folderId: folder.id, updatedAt: .now
                )
            ]
        ))
        store.failLoad = true
        let sut = SessionInfoViewModel(catalog: makeCatalog(), folderRepository: store)
        let info = SessionInfo(localID: conversationID, agentID: nil, agentCardURL: nil, sections: [])

        // When
        sut.load(info)
        await waitUntil { sut.organizationState == .failed }

        // Then: the failure reads as a failure, and a retry loads the project.
        store.failLoad = false
        sut.retryOrganization()
        await waitUntil { sut.organizationState != .loading }
        guard case .loaded(let section) = sut.organizationState else {
            return XCTFail("Expected a loaded project section after retry, got \(sut.organizationState)")
        }
        XCTAssertEqual(section.rows.first { $0.label == String(localized: "Project") }?.value, "Research")
    }

    func test_reload_discardsTheOlderLoad() async throws {
        // Given: a store that holds each load until the test releases it.
        let firstID = UUID()
        let secondID = UUID()
        let firstFolder = ConversationFolder(id: UUID(), name: "First", updatedAt: .now)
        let secondFolder = ConversationFolder(id: UUID(), name: "Second", updatedAt: .now)
        let store = SessionInfoGatedStoreDouble()
        store.snapshots = [
            ConversationFolderSnapshot(
                folders: [firstFolder],
                memberships: [
                    ConversationFolderMembership(
                        conversationId: firstID, folderId: firstFolder.id, updatedAt: .now
                    )
                ]
            ),
            ConversationFolderSnapshot(
                folders: [secondFolder],
                memberships: [
                    ConversationFolderMembership(
                        conversationId: secondID, folderId: secondFolder.id, updatedAt: .now
                    )
                ]
            )
        ]
        let sut = SessionInfoViewModel(catalog: makeCatalog(), folderRepository: store)
        let first = SessionInfo(localID: firstID, agentID: nil, agentCardURL: nil, sections: [])
        let second = SessionInfo(localID: secondID, agentID: nil, agentCardURL: nil, sections: [])

        // When: the first load is still in flight when the second replaces it.
        sut.load(first)
        await waitUntil { store.pendingLoads == 1 }
        sut.load(second)
        await waitUntil { store.pendingLoads == 2 }
        store.releaseAll()
        await waitUntil { sut.organizationState != .loading }

        // Then: the newer load's project wins.
        guard case .loaded(let section) = sut.organizationState else {
            return XCTFail("Expected a loaded project section, got \(sut.organizationState)")
        }
        XCTAssertEqual(section.rows.first { $0.label == String(localized: "Project") }?.value, "Second")
        XCTAssertEqual(section.rows.first { $0.label == String(localized: "Folder ID") }?.value,
                       secondFolder.id.uuidString)
    }

    // MARK: - Tests — Current card

    func test_load_fetchesTheCurrentCard() async throws {
        // Given
        let card = try Self.makeCard(name: "Current agent")
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(), store: StubA2AAgentStore(), fetchCard: { _ in card }
        )
        let store = SessionInfoFolderStoreDouble(snapshot: ConversationFolderSnapshot(folders: [], memberships: []))
        let sut = SessionInfoViewModel(catalog: catalog, folderRepository: store)
        let info = SessionInfo(
            localID: UUID(),
            agentID: "agent-1",
            agentCardURL: "https://agent.example.com/.well-known/agent-card.json",
            sections: []
        )

        // When
        sut.load(info)
        await waitUntil { sut.cardState != .loading }
        await waitUntil { sut.organizationState != .loading }

        // Then: the card loads beside the project, which reports the chat as unfiled.
        guard case .loaded(let section) = sut.cardState else {
            return XCTFail("Expected a loaded card section, got \(sut.cardState)")
        }
        XCTAssertEqual(section.title, String(localized: "Current Agent Card"))
        XCTAssertEqual(section.rows.first { $0.label == String(localized: "Name") }?.value, "Current agent")
        guard case .loaded(let organization) = sut.organizationState else {
            return XCTFail("Expected a loaded project section, got \(sut.organizationState)")
        }
        XCTAssertEqual(organization.rows.first { $0.label == String(localized: "Project") }?.value,
                       String(localized: "Unfiled"))
    }

    func test_cardFailure_marksFailedAndRetryLoads() async throws {
        // Given
        let card = try Self.makeCard(name: "Current agent")
        let fetcher = SessionInfoCardFetchDouble(card: card)
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(),
            store: StubA2AAgentStore(),
            fetchCard: { _ in try await fetcher.fetch() }
        )
        let store = SessionInfoFolderStoreDouble(snapshot: ConversationFolderSnapshot(folders: [], memberships: []))
        let sut = SessionInfoViewModel(catalog: catalog, folderRepository: store)
        let info = SessionInfo(
            localID: UUID(),
            agentID: "agent-1",
            agentCardURL: "https://agent.example.com/.well-known/agent-card.json",
            sections: []
        )

        // When
        sut.load(info)
        await waitUntil { sut.cardState == .failed }

        // Then: the first fetch fails, and a retry loads the card.
        sut.retryCard()
        await waitUntil { sut.cardState != .loading }
        guard case .loaded(let section) = sut.cardState else {
            return XCTFail("Expected a loaded card section after retry, got \(sut.cardState)")
        }
        XCTAssertEqual(section.rows.first { $0.label == String(localized: "Name") }?.value, "Current agent")
    }

    func test_load_withUnreadableCardURL_marksCardFailed() async throws {
        // Given
        let card = try Self.makeCard(name: "Current agent")
        let catalog = A2AAgentCatalog(
            settingsManager: MockSettingsManager(), store: StubA2AAgentStore(), fetchCard: { _ in card }
        )
        let store = SessionInfoFolderStoreDouble(snapshot: ConversationFolderSnapshot(folders: [], memberships: []))
        let sut = SessionInfoViewModel(catalog: catalog, folderRepository: store)
        let info = SessionInfo(localID: UUID(), agentID: "agent-1", agentCardURL: "http://[bad", sections: [])

        // When
        sut.load(info)
        await waitUntil { sut.cardState != .loading }

        // Then: an unreadable URL fails the card instead of fetching it, and a retry keeps it failed.
        guard case .failed = sut.cardState else {
            return XCTFail("Expected a failed card state, got \(sut.cardState)")
        }
        sut.retryCard()
        await waitUntil { sut.cardState != .loading }
        guard case .failed = sut.cardState else {
            return XCTFail("Expected a failed card state after retry, got \(sut.cardState)")
        }
    }

    // MARK: - Helpers

    private func makeCatalog() -> A2AAgentCatalog {
        A2AAgentCatalog(settingsManager: MockSettingsManager(), store: StubA2AAgentStore())
    }

    private static func makeCard(name: String) throws -> A2AAgentCard {
        let cardJSON = #"""
        {
          "name": "\#(name)",
          "description": "",
          "supportedInterfaces": [],
          "version": "1.0",
          "capabilities": {},
          "defaultInputModes": [],
          "defaultOutputModes": [],
          "skills": []
        }
        """#
        return try A2AAgentCard.decode(Data(cardJSON.utf8))
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        var attempts = 0
        while !condition(), attempts < 200 {
            try? await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
    }
}

@MainActor
private final class SessionInfoFolderStoreDouble: ConversationFolderRepositoryProtocol {
    var snapshot: ConversationFolderSnapshot
    var failLoad = false

    init(snapshot: ConversationFolderSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws -> ConversationFolderSnapshot {
        if failLoad { throw CocoaError(.fileReadUnknown) }
        return snapshot
    }

    func create(name: String) async throws -> ConversationFolder {
        ConversationFolder(id: UUID(), name: name, updatedAt: .now)
    }

    func rename(_ id: UUID, name: String) async throws {}

    func delete(_ id: UUID) async throws {}

    func move(_ conversationIDs: [UUID], to folderID: UUID?) async throws {}
}

/// Holds each `load()` until the test releases it, so two loads can be in flight at once.
@MainActor
private final class SessionInfoGatedStoreDouble: ConversationFolderRepositoryProtocol {
    var snapshots: [ConversationFolderSnapshot] = []
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var loadIndex = 0

    var pendingLoads: Int { continuations.count }

    func load() async throws -> ConversationFolderSnapshot {
        let snapshot = snapshots[min(loadIndex, snapshots.count - 1)]
        loadIndex += 1
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
        return snapshot
    }

    func releaseAll() {
        let pending = continuations
        continuations = []
        for continuation in pending { continuation.resume() }
    }

    func create(name: String) async throws -> ConversationFolder {
        ConversationFolder(id: UUID(), name: name, updatedAt: .now)
    }

    func rename(_ id: UUID, name: String) async throws {}

    func delete(_ id: UUID) async throws {}

    func move(_ conversationIDs: [UUID], to folderID: UUID?) async throws {}
}

/// Fails the first card fetch, then serves the card, so a retry can be observed.
private final class SessionInfoCardFetchDouble: @unchecked Sendable {
    private let lock = NSLock()
    private var attempts = 0
    private let card: A2AAgentCard

    init(card: A2AAgentCard) {
        self.card = card
    }

    func fetch() async throws -> A2AAgentCard {
        let isFirst = lock.withLock {
            attempts += 1
            return attempts == 1
        }
        if isFirst { throw CocoaError(.fileReadUnknown) }
        return card
    }
}