//
//  ChatView+Paste.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
import UniformTypeIdentifiers
#if os(iOS)
import ImageIO
import UIKit
#elseif os(macOS)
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
/// Images need `canAttachImages`; PDFs need `canAttachDocuments`. A `nil` result leaves the paste to the system: on
/// macOS the text field handles it, and on iOS the text view inserts it.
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

#if os(iOS)
// MARK: - SystemPasteboardContents

/// Reads the pasteboard's item providers for `ChatPasteboard`.
///
/// The pasteboard hands over item providers rather than readable bytes, so their contents are loaded once, up front,
/// before the shared decision runs. Each provider carries a file URL, an image or a PDF; plain text is only loaded when
/// a provider also declares it, so the composer can still insert it after the decision falls through. A copied file is
/// only readable during its load, and arrives without its name, so it is copied under a name its bytes justify.
struct SystemPasteboardContents: ChatPasteboardContents {
    let fileURLs: [URL]
    let hasText: Bool
    let text: String?
    private let imageBytes: (data: Data, fileExtension: String)?
    private let pdfBytes: Data?

    static func load(from providers: [NSItemProvider]) async -> SystemPasteboardContents {
        var fileURLs: [URL] = []
        var text: String?
        var image: (data: Data, fileExtension: String)?
        var pdf: Data?
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                text = await ChatDropModifier.loadText(from: provider)
            }
            if let url = await temporaryCopy(ofFileIn: provider) {
                fileURLs.append(url)
            }
            if let loaded = await ChatDropModifier.loadImageData(from: provider) {
                image = (loaded.0, (loaded.1 as NSString).pathExtension)
            }
            if let loaded = await ChatDropModifier.loadPDFData(from: provider) {
                pdf = loaded.0
            }
        }
        return SystemPasteboardContents(
            fileURLs: fileURLs,
            hasText: text != nil,
            text: text,
            imageBytes: image,
            pdfBytes: pdf
        )
    }

    func imageData() -> (data: Data, fileExtension: String)? {
        imageBytes
    }

    func pdfData() -> Data? {
        pdfBytes
    }
}

// MARK: - Private

private extension SystemPasteboardContents {
    /// Copies a provider's file to a temporary file the attachment can read later, since the pasteboard's own copy
    /// is readable only during the load, which runs off the main actor. The file keeps the provider's suggested name
    /// when that names a supported image or PDF, then its own name; otherwise its bytes decide what it is and it
    /// takes a "Pasted" name.
    nonisolated static func temporaryCopy(ofFileIn provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { url, _ in
                guard let url else { return continuation.resume(returning: nil) }
                continuation.resume(returning: copy(url, suggestedName: provider.suggestedName))
            }
        }
    }

    nonisolated private static func copy(_ url: URL, suggestedName: String?) -> URL? {
        _ = url.startAccessingSecurityScopedResource()
        defer { url.stopAccessingSecurityScopedResource() }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let name = suggestedName.flatMap { ($0 as NSString).pathExtension.isEmpty ? nil : $0 } ?? url.lastPathComponent
        let fileName: String
        if ChatDropModifier.attachmentType(forFileURL: URL(fileURLWithPath: name)) != nil {
            fileName = name
        } else if data.starts(with: Array("%PDF".utf8)) {
            fileName = "\(defaultName(for: .pdf)).pdf"
        } else if let fileExtension = imageFileExtension(of: data) {
            fileName = "\(defaultName(for: .image)).\(fileExtension)"
        } else {
            return nil
        }
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil,
              (try? data.write(to: directory.appending(path: fileName))) != nil else { return nil }
        return directory.appending(path: fileName)
    }

    nonisolated static func defaultName(for type: ChatMessage.AttachmentType) -> String {
        switch type {
        case .image: String(localized: "Pasted Image")
        case .pdf: String(localized: "Pasted Document")
        }
    }

    /// The extension of the image a file's bytes hold, since a pasteboard copy has no name to go by.
    nonisolated static func imageFileExtension(of data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let fileType = UTType(identifier) else { return nil }
        return fileType.preferredFilenameExtension ?? "png"
    }
}

// MARK: - ChatComposerPasteHandler

/// Answers the composer's text view when a paste would otherwise insert nothing, and attaches what `ChatPasteboard`
/// accepts in its place.
struct ChatComposerPasteHandler {
    // MARK: - Properties

    let canAttachImages: Bool
    let canAttachDocuments: Bool
    let onItems: ([ChatViewModel.AttachmentInput]) -> Void
    let onText: (String) -> Void

    // MARK: - Paste

    /// Whether the composer claims the paste instead of the text view. A claimed paste offers files, or attachments
    /// without text.
    func claimsPaste(on pasteboard: UIPasteboard) -> Bool {
        guard canAttachImages || canAttachDocuments else { return false }
        let types = pasteboard.types.compactMap(UTType.init)
        func offers(_ offered: UTType) -> Bool {
            types.contains { $0.conforms(to: offered) }
        }
        if offers(.fileURL) { return true }
        return !pasteboard.hasStrings && (offers(.image) || offers(.pdf))
    }

    /// Claims a paste for the composer when `claimsPaste(on:)` says so, and attaches what `ChatPasteboard` accepts.
    /// The returned task is `nil` when the paste is the text view's own.
    func handlePaste(on pasteboard: UIPasteboard) -> Task<Void, Never>? {
        guard claimsPaste(on: pasteboard) else { return nil }
        // Capture the providers now: the pasteboard can change before their bytes load.
        let providers = pasteboard.itemProviders
        return Task { await paste(from: providers) }
    }

    func paste(from providers: [NSItemProvider]) async {
        let contents = await SystemPasteboardContents.load(from: providers)
        guard let inputs = ChatPasteboard.inputs(
            from: contents,
            canAttachImages: canAttachImages,
            canAttachDocuments: canAttachDocuments
        ) else {
            if let text = contents.text { onText(text) }
            return
        }
        onItems(inputs)
    }
}

#elseif os(macOS)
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
