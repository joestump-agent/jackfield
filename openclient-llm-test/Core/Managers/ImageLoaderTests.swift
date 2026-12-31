//
//  ImageLoaderTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import Synchronization
import XCTest
@testable import openclient_llm

@MainActor
final class ImageLoaderTests: XCTestCase {
    // MARK: - Threads and repeated work

    func test_thumbnail_calledFromMainActor_readsAndDecodesOffMainThread() async throws {
        // Given
        let log = WorkLog()
        let loader = makeLoader(log: log)
        let repository = RecordingRepository(data: try jpeg(width: 40, height: 30), log: log)

        // When
        let result = await loader.thumbnail(for: attachment(), pixelSide: 10, repository: repository)

        // Then
        XCTAssertNotNil(result?.decodedImage)
        XCTAssertEqual(log.reads.withLock { $0 }, [false])
        XCTAssertEqual(log.decodes.withLock { $0 }, [false])
    }

    func test_thumbnail_cached_doesNotReadOrDecodeAgain() async throws {
        // Given
        let log = WorkLog()
        let loader = makeLoader(log: log)
        let repository = RecordingRepository(data: try jpeg(width: 40, height: 30), log: log)
        let attachment = attachment()

        // When
        XCTAssertNil(loader.cachedThumbnail(for: attachment, pixelSide: 10))
        _ = await loader.thumbnail(for: attachment, pixelSide: 10, repository: repository)
        _ = await loader.thumbnail(for: attachment, pixelSide: 10, repository: repository)

        // Then
        XCTAssertNotNil(loader.cachedThumbnail(for: attachment, pixelSide: 10))
        XCTAssertNil(loader.cachedThumbnail(for: attachment, pixelSide: 20))
        XCTAssertEqual(log.reads.withLock { $0 }.count, 1)
        XCTAssertEqual(log.decodes.withLock { $0 }.count, 1)
    }

    func test_thumbnail_cancelledBeforeItsTurn_doesNoWork() async throws {
        // Given
        let log = WorkLog()
        let loader = makeLoader(log: log)
        let repository = RecordingRepository(data: try jpeg(width: 40, height: 30), log: log)
        let attachment = attachment()

        // When
        let task = Task { await loader.thumbnail(for: attachment, pixelSide: 10, repository: repository) }
        task.cancel()
        let result = await task.value

        // Then
        XCTAssertNil(result)
        XCTAssertTrue(log.reads.withLock { $0 }.isEmpty)
        XCTAssertTrue(log.decodes.withLock { $0 }.isEmpty)
    }

    func test_thumbnail_transientAttachment_isNotCached() async throws {
        // Given
        let log = WorkLog()
        let loader = makeLoader(log: log)
        let data = try jpeg(width: 40, height: 30)
        let attachment = attachment(transientData: data)

        // When
        let result = await loader.thumbnail(
            for: attachment,
            pixelSide: 10,
            repository: RecordingRepository(data: nil, log: log)
        )

        // Then
        XCTAssertNotNil(result?.decodedImage)
        XCTAssertNil(loader.cachedThumbnail(for: attachment, pixelSide: 10))
        XCTAssertTrue(log.reads.withLock { $0 }.isEmpty)
    }

    // MARK: - Memory

    func test_thumbnail_sixTwelveMegapixelPhotos_holdOnlyThumbnailBytes() async throws {
        // Given
        let loader = ImageLoader()
        let repository = RecordingRepository(data: try jpeg(width: 4_032, height: 3_024), log: WorkLog())
        let pixelSide = 525

        // When
        var byteCount = 0
        for _ in 0..<6 {
            let result = await loader.thumbnail(for: attachment(), pixelSide: pixelSide, repository: repository)
            byteCount += try XCTUnwrap(result?.decodedImage).byteCount
        }

        // Then
        XCTAssertLessThan(byteCount, 6 * pixelSide * pixelSide * 4 * 3 / 2)
    }

    func test_thumbnail_overCacheLimit_dropsEntries() async throws {
        // Given
        let loader = ImageLoader(cacheLimit: 200_000)
        let repository = RecordingRepository(data: try jpeg(width: 200, height: 200), log: WorkLog())
        let attachments = (0..<20).map { _ in attachment() }

        // When
        for attachment in attachments {
            _ = await loader.thumbnail(for: attachment, pixelSide: 100, repository: repository)
        }

        // Then
        let cached = attachments.filter { loader.cachedThumbnail(for: $0, pixelSide: 100) != nil }
        XCTAssertFalse(cached.isEmpty)
        XCTAssertLessThan(cached.count, 6)
    }

    // MARK: - Failures

    func test_thumbnail_bytesAreNotAnImage_isUndecodable() async {
        // Given
        let repository = RecordingRepository(data: Data("not an image".utf8), log: WorkLog())

        // When
        let result = await ImageLoader().thumbnail(for: attachment(), pixelSide: 10, repository: repository)

        // Then
        guard case .undecodable = result else { return XCTFail("Expected undecodable") }
    }

    func test_thumbnail_missingFile_isUnreadableAndTriedAgain() async throws {
        // Given
        let loader = ImageLoader()
        let attachment = attachment()

        // When
        let missing = await loader.thumbnail(
            for: attachment,
            pixelSide: 10,
            repository: RecordingRepository(data: nil, log: WorkLog())
        )
        let restored = await loader.thumbnail(
            for: attachment,
            pixelSide: 10,
            repository: RecordingRepository(data: try jpeg(width: 40, height: 30), log: WorkLog())
        )

        // Then
        guard case .unreadable = missing else { return XCTFail("Expected unreadable") }
        XCTAssertNotNil(restored?.decodedImage)
    }

    // MARK: - Remote images

    func test_remoteImage_decoded_isCachedWithItsBytes() async throws {
        // Given
        let loader = ImageLoader()
        let url = try XCTUnwrap(URL(string: "https://example.test/a.jpg"))
        let data = try jpeg(width: 400, height: 100)

        // When
        XCTAssertNil(loader.cachedRemoteImage(for: url))
        let image = await loader.remoteImage(from: data, url: url, pixelWidth: 200)

        // Then
        XCTAssertEqual(image?.cgImage.width, 200)
        XCTAssertEqual(image?.isFullSize, false)
        XCTAssertEqual(loader.cachedRemoteImage(for: url)?.data, data)
        XCTAssertEqual(loader.cachedRemoteImage(for: url)?.image.cgImage.width, 200)
    }

    // MARK: - Layout

    func test_attachmentImageView_thumbnailArrives_keepsItsSize() async throws {
        // Given
        let loader = ImageLoader()
        let repository = RecordingRepository(data: try jpeg(width: 400, height: 300), log: WorkLog())
        let attachment = attachment()
        let displayScale = 2.0
        let view = AttachmentImageView(attachment: attachment, repository: repository, loader: loader)
            .environment(\.displayScale, displayScale)

        // When
        let loading = size(of: view)
        _ = await loader.thumbnail(for: attachment, pixelSide: Int(175 * displayScale), repository: repository)
        XCTAssertNotNil(loader.cachedThumbnail(for: attachment, pixelSide: Int(175 * displayScale)))
        let loaded = size(of: view)

        // Then
        XCTAssertEqual(loading, CGSize(width: 175, height: 175))
        XCTAssertEqual(loaded, loading)
    }

    // MARK: - Private

    private func size(of view: some View) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 1_000, height: 1_000))
    }

    private func attachment(transientData: Data? = nil) -> ChatMessage.Attachment {
        ChatMessage.Attachment(
            type: .image,
            fileName: "photo.jpg",
            mimeType: "image/jpeg",
            fileRelativePath: "",
            transientData: transientData
        )
    }

    private func makeLoader(log: WorkLog) -> ImageLoader {
        ImageLoader { data, target in
            log.decodes.withLock { $0.append(Thread.isMainThread) }
            return ImageDecoder.decode(data, target: target)
        }
    }

    private func jpeg(width: Int, height: Int) throws -> Data {
        try TestImage.data(width: width, height: height)
    }
}

// MARK: - Test doubles

private extension ImageLoadResult {
    var decodedImage: DecodedImage? {
        guard case .image(let image) = self else { return nil }
        return image
    }
}

/// Whether each read and decode ran on the main thread.
nonisolated private final class WorkLog: Sendable {
    let reads = Mutex<[Bool]>([])
    let decodes = Mutex<[Bool]>([])
}

nonisolated private struct RecordingRepository: AttachmentRepositoryProtocol {
    let data: Data?
    let log: WorkLog

    func load(attachment: ChatMessage.Attachment) throws -> Data {
        log.reads.withLock { $0.append(Thread.isMainThread) }
        guard let data else { throw AttachmentRepositoryError.fileNotFound }
        return data
    }

    func save(data: Data, for attachment: ChatMessage.Attachment, conversationId: UUID) throws -> String {
        throw AttachmentRepositoryError.invalidPath
    }

    func delete(attachment: ChatMessage.Attachment) throws {
        throw AttachmentRepositoryError.invalidPath
    }

    func deleteAll(forConversationId conversationId: UUID) throws {
        throw AttachmentRepositoryError.invalidPath
    }

    func deleteAll() throws {
        throw AttachmentRepositoryError.invalidPath
    }
}
