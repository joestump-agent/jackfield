//
//  SeededLibraryTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 12/30/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import ImageIO
import XCTest
@testable import openclient_llm

@MainActor
final class SeededLibraryTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        try await super.tearDown()
    }

    // MARK: - Tests — Content

    func test_write_standardContent_loadsAsTheLibraryTheIssueDescribes() async throws {
        // Given: small photos, whose full size the next test checks once.
        var content = SeededLibraryContent()
        content.photoWidth = 40
        content.photoHeight = 30

        // When
        try content.write(to: directory)
        let storage = ConversationStorage(
            cloudSyncManager: MockCloudSyncManager(),
            attachmentRepository: AttachmentRepository(baseURL: directory), baseDirectory: directory
        )
        let conversations = try await storage.loadLocal()

        // Then
        XCTAssertEqual(conversations, content.conversations())
        XCTAssertEqual(conversations.count, 300)
        XCTAssertEqual(conversations[0].messages.count, 500)
        XCTAssertEqual(conversations[1].messages.filter { $0.toolCalls?.isEmpty == false }.count, 50)
        XCTAssertEqual(conversations[1].messages.filter { $0.role == .tool }.count, 50)
        let photos = conversations[2].messages.flatMap(\.attachments)
        XCTAssertEqual(photos.count, 6)
        for photo in photos {
            XCTAssertFalse(try AttachmentRepository(baseURL: directory).load(attachment: photo).isEmpty)
        }
        let messageIDs = conversations.flatMap(\.messages).map(\.id)
        XCTAssertEqual(Set(messageIDs).count, messageIDs.count)
        for conversation in conversations { try conversation.validateContextMetadata() }
    }

    func test_write_photo_isTwelveMegapixels() throws {
        var content = SeededLibraryContent()
        content.chatCount = 3
        content.photoCount = 1

        try content.write(to: directory)

        let photo = try XCTUnwrap(content.conversations()[2].messages.first?.attachments.first)
        let url = directory.appending(path: photo.fileRelativePath) as CFURL
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertEqual(properties?[kCGImagePropertyPixelWidth] as? Int, 4_032)
        XCTAssertEqual(properties?[kCGImagePropertyPixelHeight] as? Int, 3_024)
    }

    func test_mcpDiscovery_standardContent_hasTwoHundredUsableTools() {
        let discovery = SeededLibraryContent().mcpDiscovery()

        XCTAssertEqual(discovery.tools.count, 200)
        XCTAssertEqual(Set(discovery.tools.map(\.id)).count, 200)
        XCTAssertTrue(discovery.tools.allSatisfy { $0.isInputSchemaSupported && $0.rawInputSchemaData != nil })
        XCTAssertTrue(Set(discovery.tools.map(\.serverId)).isSubset(of: discovery.servers.map(\.serverId)))
    }

    // MARK: - Tests — Isolation

    func test_prepare_existingLibrary_keepsItsFiles() throws {
        var content = SeededLibraryContent()
        content.chatCount = 3
        content.photoCount = 0
        try SeededLibrary.prepare(at: directory, content: content)
        let changed = directory.appending(path: "changed")
        try Data("kept".utf8).write(to: changed)

        try SeededLibrary.prepare(at: directory, content: content)

        XCTAssertTrue(FileManager.default.fileExists(atPath: changed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path + ".partial"))
    }

    func test_appDataLocation_withoutTheLaunchArgument_isTheUsersLibrary() {
        XCTAssertFalse(SeededLibrary.isActive)
        XCTAssertFalse(AppDataLocation.isSeeded)
        XCTAssertEqual(AppDataLocation.documentsURL.path, URL.documentsDirectory.path)
        XCTAssertTrue(AppDataLocation.defaults === UserDefaults.standard)
        XCTAssertEqual(AppDataLocation.keychainService, "wtf.stump.jackfield")
        XCTAssertNil(AppDataLocation.seededMCPDiscovery)
    }

    func test_seededProfile_sharesNoNameWithTheUsersLibrary() {
        XCTAssertNotEqual(SeededLibrary.keychainService, AppDataLocation.keychainService)
        XCTAssertNotEqual(SeededLibrary.defaultsSuiteName, Bundle.main.bundleIdentifier)
        XCTAssertNotEqual(SeededLibrary.defaultsSuiteName, AppGroupStore.suiteName)
        // Without this flag, launch would erase the seeded profile.
        XCTAssertEqual(SeededLibrary.onboardingKey, SettingsManager.Keys.isOnboardingCompleted)
        XCTAssertEqual(SeededLibraryContent.profileFileName, UserProfileManager.fileName)
    }

    /// A store that names the user's locations itself would let a seeded run change the user's data.
    func test_sharedSources_takeTheUsersLocationsFromAppDataLocation() throws {
        let shared = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "openclient-llm/Shared")
        guard let files = FileManager.default.enumerator(at: shared, includingPropertiesForKeys: nil) else {
            throw XCTSkip("The sources are not on this machine")
        }
        let sources = files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        try XCTSkipIf(sources.isEmpty, "The sources are not on this machine")
        let names = [
            ".documentDirectory", "URL.documentsDirectory", "UserDefaults = .standard", "UserDefaults.standard",
            "?? .standard", "service: String = \"wtf"
        ]
        let offenders = try sources.filter { $0.lastPathComponent != "AppDataLocation.swift" }.filter { url in
            let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            return lines.contains { line in names.contains { line.contains($0) } }
        }
        XCTAssertEqual(offenders.map(\.lastPathComponent), [])
    }
}
