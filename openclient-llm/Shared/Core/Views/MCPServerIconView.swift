//
//  MCPServerIconView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// Shows an MCP server's brand icon, or a system image while the icon loads and when none matches
/// the server's name. Monochrome icons take the surrounding foreground style.
struct MCPServerIconView: View {
    private enum LoadedIcon {
        case shape(SVGPathGeometry)
        case image(Image)
    }

    let reference: MCPServerIconReference?
    let fallbackSystemImage: String
    let size: CGFloat
    let loader: MCPServerIconLoader
    @State private var icon: LoadedIcon?

    init(
        reference: MCPServerIconReference?,
        fallbackSystemImage: String = "server.rack",
        size: CGFloat = 28,
        loader: MCPServerIconLoader = .shared
    ) {
        self.reference = reference
        self.fallbackSystemImage = fallbackSystemImage
        self.size = size
        self.loader = loader
    }

    var body: some View {
        Group {
            switch icon {
            case .shape(let geometry):
                SVGPathShape(geometry: geometry)
                    .fill(style: FillStyle(eoFill: geometry.usesEvenOddFillRule))
            case .image(let image):
                image
                    .resizable()
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: size / 5))
            case nil:
                Image(systemName: fallbackSystemImage)
            }
        }
        .frame(width: size, height: size)
        .task(id: reference) {
            await load()
        }
        .accessibilityHidden(true)
    }

    private func load() async {
        icon = nil
        guard let reference else { return }
        guard let payload = await loader.payload(for: reference), !Task.isCancelled else { return }
        switch payload {
        case .vector(let geometry):
            icon = .shape(geometry)
        case .bitmap(let data):
            icon = Self.makeImage(from: data).map(LoadedIcon.image)
        }
    }

    private static func makeImage(from data: Data) -> Image? {
        #if os(macOS)
        return NSImage(data: data).map(Image.init(nsImage:))
        #else
        return UIImage(data: data).map(Image.init(uiImage:))
        #endif
    }
}

// MARK: - SVGPathShape

/// Fills an SVG outline, scaled uniformly and centered into the offered frame.
nonisolated struct SVGPathShape: Shape {
    let geometry: SVGPathGeometry

    nonisolated func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / geometry.width, rect.height / geometry.height)
        let offsetX = rect.midX - geometry.width * scale / 2
        let offsetY = rect.midY - geometry.height * scale / 2
        var path = Path()
        for element in geometry.elements {
            switch element {
            case .move(let point):
                path.move(to: point)
            case .line(let point):
                path.addLine(to: point)
            case .curve(let control1, let control2, let point):
                path.addCurve(to: point, control1: control1, control2: control2)
            case .close:
                path.closeSubpath()
            }
        }
        return scale > 0
            ? path.applying(CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: offsetX, y: offsetY))
            : path
    }
}

#Preview("Brand icon, loading, and fallback") {
    let geometry = SVGPathGeometry(
        width: 24,
        height: 24,
        usesEvenOddFillRule: false,
        elements: [
            .move(CGPoint(x: 12, y: 0)),
            .curve(CGPoint(x: 5.4, y: 0), CGPoint(x: 0, y: 5.4), CGPoint(x: 0, y: 12)),
            .curve(CGPoint(x: 0, y: 18.6), CGPoint(x: 5.4, y: 24), CGPoint(x: 12, y: 24)),
            .curve(CGPoint(x: 18.6, y: 24), CGPoint(x: 24, y: 18.6), CGPoint(x: 24, y: 12)),
            .curve(CGPoint(x: 24, y: 5.4), CGPoint(x: 18.6, y: 0), CGPoint(x: 12, y: 0)),
            .close
        ]
    )
    return HStack(spacing: 24) {
        SVGPathShape(geometry: geometry)
            .fill()
            .frame(width: 28, height: 28)
        MCPServerIconView(reference: nil)
        MCPServerIconView(
            reference: MCPServerIconReference(source: .simpleIcons, name: "github"),
            loader: MCPServerIconLoader(fetcher: PreviewIconFetcher())
        )
    }
    .padding()
    .background(.background.secondary)
}

private nonisolated struct PreviewIconFetcher: MCPServerIconFetching {
    func fetch(_ request: MCPServerIconRequest) async throws -> Data {
        throw MCPServerIconFetchError.httpStatus(404)
    }
}
