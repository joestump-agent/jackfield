//
//  MarkdownImageView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 29/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// A remote image, downloaded once and decoded off the main actor for the width it is shown at.
struct MarkdownImageView: View {
    // MARK: - Properties

    /// Widths are rounded up to a multiple of this, so resizing a window rarely decodes again.
    private static let pixelWidthStep = 512

    let alt: String
    let urlString: String
    var onLayoutChanged: (() -> Void)?

    private let loader: ImageLoader
    @Environment(\.displayScale) private var displayScale
    @State private var loadState: LoadState = .loading
    @State private var download: Download?
    @State private var width: CGFloat = 0

    // MARK: - Init

    init(
        alt: String,
        urlString: String,
        onLayoutChanged: (() -> Void)? = nil,
        loader: ImageLoader = .shared
    ) {
        self.alt = alt
        self.urlString = urlString
        self.onLayoutChanged = onLayoutChanged
        self.loader = loader
    }

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                switch displayedState {
                case .loading:
                    ProgressView()
                        .accessibilityLabel(String(localized: "Loading image..."))
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                case .loaded(let image):
                    Image(image.cgImage, scale: image.scale, label: Text(alt))
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                        )
                case .failed:
                    HStack(spacing: 6) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                        Text("Image could not be loaded")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }

            if !alt.isEmpty {
                Text(alt)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            width = newWidth
        }
        .task {
            await loadImage()
        }
        .task(id: decodeRequest) {
            await decodeImage()
        }
    }
}

// MARK: - Load State

private extension MarkdownImageView {
    struct Download {
        let url: URL
        let data: Data
    }

    struct DecodeRequest: Equatable {
        let hasDownload: Bool
        let pixelWidth: Int
    }

    enum LoadState {
        case loading
        case loaded(DecodedImage)
        case failed
    }

    /// An image that is already cached shows in the first frame, so a row that scrolls back into view keeps its height.
    var displayedState: LoadState {
        guard case .loading = loadState,
              let url = URL(string: urlString),
              let cached = loader.cachedRemoteImage(for: url) else { return loadState }
        return .loaded(cached.image)
    }

    var decodeRequest: DecodeRequest {
        let steps = (width * displayScale / CGFloat(Self.pixelWidthStep)).rounded(.up)
        return DecodeRequest(hasDownload: download != nil, pixelWidth: Int(steps) * Self.pixelWidthStep)
    }

    func loadImage() async {
        guard download == nil else { return }
        guard let url = URL(string: urlString) else {
            finishLoading(with: .failed)
            return
        }
        if let cached = loader.cachedRemoteImage(for: url) {
            download = Download(url: url, data: cached.data)
            finishLoading(with: .loaded(cached.image))
            return
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            download = Download(url: url, data: data)
        } catch {
            finishLoading(with: .failed)
        }
    }

    func decodeImage() async {
        let pixelWidth = decodeRequest.pixelWidth
        guard let download, pixelWidth > 0 else { return }
        var isFirstImage = true
        if case .loaded(let image) = loadState {
            if image.isFullSize || image.cgImage.width >= pixelWidth { return }
            isFirstImage = false
        }
        let image = await loader.remoteImage(from: download.data, url: download.url, pixelWidth: pixelWidth)
        guard !Task.isCancelled else { return }
        if isFirstImage {
            finishLoading(with: image.map(LoadState.loaded) ?? .failed)
        } else if let image {
            loadState = .loaded(image)
        }
    }

    func finishLoading(with state: LoadState) {
        loadState = state
        onLayoutChanged?()
    }
}

#Preview {
    VStack(spacing: 16) {
        MarkdownImageView(
            alt: "Swift logo",
            urlString: "https://developer.apple.com/swift/images/swift-og.png"
        )
        MarkdownImageView(alt: "", urlString: "https://invalid.url/notfound.png")
    }
    .padding()
    .frame(width: 320)
}
