//
//  ImageLoader.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - ImageLoadResult

nonisolated enum ImageLoadResult: Sendable {
    case image(DecodedImage)
    /// The bytes were read, but they are not an image.
    case undecodable
    /// The bytes could not be read.
    case unreadable
}

// MARK: - ImageLoader

/// Loads and decodes images off the main actor and caches the small ones shown in a transcript.
///
/// The actor decodes one image at a time, so the memory needed to decode a full-size original is never multiplied by
/// the number of images that appear together.
actor ImageLoader {
    // MARK: - Types

    typealias Decode = @Sendable (Data, ImageDecodeTarget) -> DecodedImage?

    /// A remote image with its encoded bytes, which allow a larger decode without another download.
    struct RemoteImage: Sendable {
        let data: Data
        let image: DecodedImage
    }

    // MARK: - Properties

    static let shared = ImageLoader()
    static let defaultCacheLimit = 64 * 1_024 * 1_024

    private let cache: ImageCache
    private let decode: Decode

    // MARK: - Init

    init(
        cacheLimit: Int = ImageLoader.defaultCacheLimit,
        decode: @escaping Decode = { ImageDecoder.decode($0, target: $1) }
    ) {
        cache = ImageCache(costLimit: cacheLimit)
        self.decode = decode
    }

    // MARK: - Attachments

    /// A thumbnail that is already cached. Reads and decodes nothing.
    nonisolated func cachedThumbnail(for attachment: ChatMessage.Attachment, pixelSide: Int) -> DecodedImage? {
        cache.entry(for: .attachment(attachment.id, pixelSide: pixelSide))?.image
    }

    /// The thumbnail that fills a square of `pixelSide`, or `nil` when the calling task was cancelled.
    @concurrent
    nonisolated func thumbnail(
        for attachment: ChatMessage.Attachment,
        pixelSide: Int,
        repository: any AttachmentRepositoryProtocol
    ) async -> ImageLoadResult? {
        if let cached = cachedThumbnail(for: attachment, pixelSide: pixelSide) { return .image(cached) }
        guard !Task.isCancelled else { return nil }
        guard let data = attachment.transientData ?? (try? repository.load(attachment: attachment)) else {
            return .unreadable
        }
        guard let image = await decoded(data, target: .fill(side: pixelSide)) else {
            return Task.isCancelled ? nil : .undecodable
        }
        // Transient bytes belong to a chat that keeps nothing, so their thumbnail lives only as long as its view.
        if attachment.transientData == nil {
            cache.insert(ImageCache.Entry(image: image), for: .attachment(attachment.id, pixelSide: pixelSide))
        }
        return .image(image)
    }

    /// The untouched bytes, for the preview and for saving or copying the image.
    @concurrent
    nonisolated func originalData(
        for attachment: ChatMessage.Attachment,
        repository: any AttachmentRepositoryProtocol
    ) async -> Data? {
        attachment.transientData ?? (try? repository.load(attachment: attachment))
    }

    // MARK: - Remote images

    /// A remote image that was already downloaded and decoded. Never starts a download.
    nonisolated func cachedRemoteImage(for url: URL) -> RemoteImage? {
        guard let entry = cache.entry(for: .remote(url)), let data = entry.data else { return nil }
        return RemoteImage(data: data, image: entry.image)
    }

    /// Decodes the downloaded bytes of a remote image for a width in pixels.
    func remoteImage(from data: Data, url: URL, pixelWidth: Int) -> DecodedImage? {
        guard let image = decoded(data, target: .width(pixelWidth)) else { return nil }
        cache.insert(ImageCache.Entry(image: image, data: data), for: .remote(url))
        return image
    }

    // MARK: - Decoding

    /// Decodes without caching. `nil` when the bytes are not an image or the calling task was cancelled.
    func decoded(_ data: Data, target: ImageDecodeTarget) -> DecodedImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool { decode(data, target) }
    }
}

// MARK: - ImageCache

/// Decoded images, limited by the bytes they hold.
///
/// `@unchecked Sendable`: the only stored property is an immutable reference to an `NSCache`, which is documented as
/// safe to use from several threads without a lock, and its keys and values are immutable.
nonisolated private final class ImageCache: @unchecked Sendable {
    enum Source: Hashable {
        case attachment(UUID, pixelSide: Int)
        case remote(URL)
    }

    final class Entry {
        let image: DecodedImage
        let data: Data?

        var cost: Int { image.byteCount + (data?.count ?? 0) }

        init(image: DecodedImage, data: Data? = nil) {
            self.image = image
            self.data = data
        }
    }

    private final class Key: NSObject {
        let source: Source

        init(_ source: Source) {
            self.source = source
        }

        override var hash: Int { source.hashValue }

        override func isEqual(_ object: Any?) -> Bool {
            (object as? Key)?.source == source
        }
    }

    private let storage = NSCache<Key, Entry>()

    init(costLimit: Int) {
        storage.totalCostLimit = costLimit
    }

    func entry(for source: Source) -> Entry? {
        storage.object(forKey: Key(source))
    }

    func insert(_ entry: Entry, for source: Source) {
        storage.setObject(entry, forKey: Key(source), cost: entry.cost)
    }
}
