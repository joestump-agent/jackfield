//
//  AttachmentImageView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 16/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
#if canImport(UIKit)
import SwiftUI
#elseif canImport(AppKit)
import AppKit
#endif

/// Async image thumbnail for a `ChatMessage.Attachment` stored on disk.
///
/// Shows a loading placeholder of the thumbnail's size while `ImageLoader` reads and decodes the file off the main
/// actor, then the thumbnail or a fallback document card on failure. The view never holds the full-size image: the
/// preview, saving, and copying read the original file again.
struct AttachmentImageView: View {
    // MARK: - Properties

    let attachment: ChatMessage.Attachment
    var thumbnailSize: CGFloat = 175
    var onReattach: (() -> Void)?

    private let repository: AttachmentRepositoryProtocol
    private let loader: ImageLoader

    @Environment(\.displayScale) private var displayScale
    @State private var result: ImageLoadResult?
    @State private var expandedImage: ExpandedImage?
#if os(macOS)
    @State private var imageToExport: Data?
#endif

    // MARK: - Init

    init(
        attachment: ChatMessage.Attachment,
        thumbnailSize: CGFloat = 175,
        onReattach: (() -> Void)? = nil,
        repository: AttachmentRepositoryProtocol = AttachmentRepository(),
        loader: ImageLoader = .shared
    ) {
        self.attachment = attachment
        self.thumbnailSize = thumbnailSize
        self.onReattach = onReattach
        self.repository = repository
        self.loader = loader
    }

    // MARK: - View

    var body: some View {
        Group {
            switch displayedResult {
            case .image(let image):
                thumbnail(image)
            case .undecodable, .unreadable:
                fallbackCard
            case nil:
                loadingPlaceholder
            }
        }
        .task(id: attachment.id) {
            if case .image = result { return }
            guard let loaded = await loader.thumbnail(
                for: attachment,
                pixelSide: pixelSide,
                repository: repository
            ), !Task.isCancelled else { return }
            result = loaded
        }
        .sheet(item: $expandedImage) { image in
            ImagePreviewView(image: image)
        }
        .overlay(alignment: .bottomTrailing) {
            if let onReattach, canReattach {
                Button(action: onReattach) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Attach Again"))
                .help(String(localized: "Attach Again"))
                .padding(4)
            }
        }
#if os(macOS)
        .imageExporter(data: $imageToExport)
#endif
    }
}

// MARK: - Private

private extension AttachmentImageView {
    var pixelSide: Int {
        Int((thumbnailSize * displayScale).rounded(.up))
    }

    /// A cached thumbnail shows in the first frame, so a row that scrolls back into view does not flash.
    var displayedResult: ImageLoadResult? {
        result ?? loader.cachedThumbnail(for: attachment, pixelSide: pixelSide).map(ImageLoadResult.image)
    }

    var canReattach: Bool {
        switch displayedResult {
        case .image, .undecodable: true
        case .unreadable, nil: false
        }
    }

    func thumbnail(_ image: DecodedImage) -> some View {
        Image(image.cgImage, scale: image.scale, label: Text("Image attachment \(attachment.fileName)"))
            .resizable()
            .scaledToFill()
            .frame(width: thumbnailSize, height: thumbnailSize)
            .clipShape(.rect(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
            .onTapGesture { openPreview() }
            .contextMenu { imageContextMenu }
            .accessibilityLabel(Text("Image attachment \(attachment.fileName)"))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(String(localized: "Opens the image preview"))
    }

    var loadingPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(.quaternary)
                .frame(width: thumbnailSize, height: thumbnailSize)
            ProgressView()
                .accessibilityLabel(Text("Loading image \(attachment.fileName)"))
                .tint(.secondary)
        }
    }

    var fallbackCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.fileName)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Text(String(localized: "Image"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }

    @ViewBuilder
    var imageContextMenu: some View {
        if let onReattach {
            Button(action: onReattach) {
                Label(String(localized: "Attach Again"), systemImage: "plus.circle")
            }
        }
        #if os(iOS)
        Button {
            withOriginalData(saveImageToPhotos)
        } label: {
            Label(String(localized: "Save to Photos"), systemImage: "photo.badge.plus")
        }
        #elseif os(macOS)
        Button {
            withOriginalData { imageToExport = $0 }
        } label: {
            Label(String(localized: "Save Image..."), systemImage: "arrow.down.circle")
        }
        #endif
        Button {
            withOriginalData(copyImageToClipboard)
        } label: {
            Label(String(localized: "Copy Image"), systemImage: "doc.on.doc")
        }
    }

    func openPreview() {
        withOriginalData { data in
            guard let bitmap = await loader.decoded(data, target: .full), expandedImage == nil else { return }
            expandedImage = ExpandedImage(data: data, bitmap: bitmap)
        }
    }

    func withOriginalData(_ action: @escaping (Data) async -> Void) {
        Task {
            guard let data = await loader.originalData(for: attachment, repository: repository) else { return }
            await action(data)
        }
    }

    #if os(iOS)
    func saveImageToPhotos(_ data: Data) {
        guard let image = UIImage(data: data) else { return }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
    }
    #endif

    func copyImageToClipboard(_ data: Data) {
        #if os(iOS)
        guard let image = UIImage(data: data) else { return }
        UIPasteboard.general.image = image
        #elseif os(macOS)
        guard let image = NSImage(data: data) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        #endif
    }
}

#Preview {
    AttachmentImageView(
        attachment: ChatMessage.Attachment(
            type: .image,
            fileName: "preview.jpg",
            mimeType: "image/jpeg",
            fileRelativePath: ""
        )
    )
}

#Preview("Reusable Image") {
    AttachmentImageView(
        attachment: ChatMessage.Attachment(
            type: .image, fileName: "Photo 1.gif", mimeType: "image/gif", fileRelativePath: "",
            transientData: Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")
        ),
        onReattach: {}
    )
    .padding()
}
