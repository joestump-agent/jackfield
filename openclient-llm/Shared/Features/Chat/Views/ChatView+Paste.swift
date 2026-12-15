//
//  ChatView+Paste.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
import SwiftUI
#endif

// MARK: - ChatPasteboardContents

/// The parts of a pasteboard the composer looks at when deciding what a paste means.
///
/// Image and PDF bytes are read on demand, so a text paste never loads a large image representation it ignores.
protocol ChatPasteboardContents {
    var fileURLs: [URL] { get }
    var hasText: Bool { get }
    func imageData() -> (data: Data, fileExtension: String)?
    func pdfData() -> Data?
}

// MARK: - ChatPasteboard

/// Decides whether a paste into the composer attaches files instead of inserting text.
///
/// Precedence:
/// 1. File URLs, such as files copied in Finder, attach the supported images and PDFs among them. When none is
///    supported, the paste is left to the text field.
/// 2. Any plain text is left to the text field, so rich text that also carries an image rendering pastes as text.
/// 3. Image data attaches as one image; otherwise PDF data attaches as one document.
///
/// Images need `canAttachImages`; PDFs need `canAttachDocuments`. A `nil` result leaves the paste to the system.
enum ChatPasteboard {
    static func inputs(
        from contents: some ChatPasteboardContents,
        canAttachImages: Bool,
        canAttachDocuments: Bool
    ) -> [ChatViewModel.AttachmentInput]? {
        func isAllowed(_ type: ChatMessage.AttachmentType) -> Bool {
            switch type {
            case .image: canAttachImages
            case .pdf: canAttachDocuments
            }
        }

        let fileURLs = contents.fileURLs
        if !fileURLs.isEmpty {
            let supported = fileURLs.filter { url in
                ChatDropModifier.attachmentType(forFileURL: url).map(isAllowed) ?? false
            }
            guard !supported.isEmpty else { return nil }
            return supported.map { url in
                ChatViewModel.AttachmentInput { ChatDropModifier.fileValue(at: url) }
            }
        }

        guard !contents.hasText else { return nil }

        // Capture bytes now: the pasteboard can change before the preparation queue reaches this input.
        if canAttachImages, let image = contents.imageData() {
            let fileName = "\(String(localized: "Pasted Image")).\(image.fileExtension)"
            return [ChatViewModel.AttachmentInput { .file(image.data, fileName, .image) }]
        }
        if canAttachDocuments, let pdf = contents.pdfData() {
            let fileName = "\(String(localized: "Pasted Document")).pdf"
            return [ChatViewModel.AttachmentInput { .file(pdf, fileName, .pdf) }]
        }
        return nil
    }
}

#if os(macOS)
// MARK: - SystemPasteboardContents

/// Reads `NSPasteboard` for `ChatPasteboard`, preferring formats the image preparation keeps without re-encoding.
struct SystemPasteboardContents: ChatPasteboardContents {
    let pasteboard: NSPasteboard

    private static let imageTypes: [(NSPasteboard.PasteboardType, String)] = [
        (.png, "png"),
        (NSPasteboard.PasteboardType(UTType.jpeg.identifier), "jpg"),
        (NSPasteboard.PasteboardType(UTType.heic.identifier), "heic"),
        (NSPasteboard.PasteboardType(UTType.gif.identifier), "gif"),
        (.tiff, "tiff")
    ]

    var fileURLs: [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return urls as? [URL] ?? []
    }

    var hasText: Bool {
        pasteboard.availableType(from: [.string]) != nil
    }

    func imageData() -> (data: Data, fileExtension: String)? {
        for (type, fileExtension) in Self.imageTypes {
            if let data = pasteboard.data(forType: type) { return (data, fileExtension) }
        }
        return nil
    }

    func pdfData() -> Data? {
        pasteboard.data(forType: .pdf)
    }
}

// MARK: - ChatPasteKeyMonitor

/// Lets Command-V attach images and PDFs while the composer's text field is focused in the key window.
///
/// The text field's editor cannot paste image-only content, so the shortcut never reaches SwiftUI's paste handlers.
/// A local key monitor sees it first, attaches what `ChatPasteboard` accepts, and passes every other paste through.
struct ChatPasteKeyMonitor: ViewModifier {
    // MARK: - Properties

    let isActive: Bool
    let canAttachImages: Bool
    let canAttachDocuments: Bool
    let onItems: ([ChatViewModel.AttachmentInput]) -> Void

    @State private var monitor = MonitorToken()

    // MARK: - Body

    func body(content: Content) -> some View {
        content
            .onAppear { install() }
            .onChange(of: configuration) { install() }
            .onDisappear { remove() }
    }

    nonisolated static func isPasteShortcut(_ event: NSEvent) -> Bool {
        event.type == .keyDown
            && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "v"
    }
}

// MARK: - Private

private extension ChatPasteKeyMonitor {
    /// Holds the installed monitor by reference, so install and remove never depend on SwiftUI committing state.
    final class MonitorToken {
        var value: Any?
    }

    struct Configuration: Equatable {
        let isActive: Bool
        let canAttachImages: Bool
        let canAttachDocuments: Bool
    }

    var configuration: Configuration {
        Configuration(isActive: isActive, canAttachImages: canAttachImages, canAttachDocuments: canAttachDocuments)
    }

    func install() {
        remove()
        guard isActive, canAttachImages || canAttachDocuments else { return }
        let configuration = configuration
        let onItems = onItems
        monitor.value = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard Self.isPasteShortcut(event) else { return event }
            let isHandled = MainActor.assumeIsolated {
                guard let inputs = ChatPasteboard.inputs(
                    from: SystemPasteboardContents(pasteboard: .general),
                    canAttachImages: configuration.canAttachImages,
                    canAttachDocuments: configuration.canAttachDocuments
                ) else { return false }
                onItems(inputs)
                return true
            }
            return isHandled ? nil : event
        }
    }

    func remove() {
        guard let value = monitor.value else { return }
        NSEvent.removeMonitor(value)
        monitor.value = nil
    }
}
#endif
