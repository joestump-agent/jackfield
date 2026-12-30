//
//  ChatComposerPasteTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import UniformTypeIdentifiers
import XCTest
@testable import openclient_llm

#if os(iOS)
@MainActor
final class ChatComposerPasteTests: XCTestCase {
    // MARK: - Images

    func test_load_imageOnly_attachesPastedImage() async throws {
        // Given
        let contents = await SystemPasteboardContents.load(from: [image(Data([1, 2, 3]))])

        // When
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: true))

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values, [.init(data: Data([1, 2, 3]), fileName: "Pasted Image.png", type: .image)])
    }

    func test_load_imageWhenImagesNotAllowed_leavesPasteUnattached() async throws {
        // Given
        let contents = await SystemPasteboardContents.load(from: [image(Data([1]))])

        // When
        let inputs = paste(contents, images: false, documents: true)

        // Then
        XCTAssertNil(inputs)
    }

    // MARK: - Documents

    func test_load_pdfOnly_attachesPastedDocument() async throws {
        // Given
        let contents = await SystemPasteboardContents.load(from: [pdf(Data([4]))])

        // When
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: true))

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values, [.init(data: Data([4]), fileName: "Pasted Document.pdf", type: .pdf)])
    }

    // MARK: - Files

    func test_load_fileWithoutExtension_copiesSupportedBytesUnderAPastedName() async throws {
        // Given: the pasteboard keeps a copied file in its cache, without its name or extension.
        let directory = try temporaryDirectory()
        let cached = directory.appending(path: "2d8b340cb22ab9a0abab99c60fca91ffec69ec51")
        try write(Data("%PDF-1.7".utf8), to: cached)
        let contents = await SystemPasteboardContents.load(from: [file(cached)])

        // When
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: true))

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values, [.init(data: Data("%PDF-1.7".utf8), fileName: "Pasted Document.pdf", type: .pdf)])
    }

    func test_load_fileWithoutExtension_orUnsupportedBytes_leavesPasteUnattached() async throws {
        // Given
        let directory = try temporaryDirectory()
        let notes = try write(Data("shopping".utf8), to: directory.appending(path: "cache-copy"))
        let contents = await SystemPasteboardContents.load(from: [file(notes)])

        // When / Then
        XCTAssertNil(paste(contents, images: true, documents: true))
    }

    func test_load_copiedFiles_attachSupportedFilesAndSkipOthers() async throws {
        // Given
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let screenshot = try write(Data([1]), to: directory.appending(path: "shot.PNG"))
        let notes = try write(Data([2]), to: directory.appending(path: "notes.txt"))
        let paper = try write(Data([3]), to: directory.appending(path: "paper.pdf"))
        let contents = await SystemPasteboardContents.load(from: [notes, screenshot, paper].map(file))

        // When
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: true))

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values, [
            .init(data: Data([1]), fileName: "shot.PNG", type: .image),
            .init(data: Data([3]), fileName: "paper.pdf", type: .pdf)
        ])
    }

    // MARK: - Mixed text

    func test_load_imageWithText_leavesPasteUnattachedAndKeepsText() async throws {
        // Given
        let contents = await SystemPasteboardContents.load(from: [image(Data([1]), text: "https://example.com/cat")])

        // When
        let inputs = paste(contents, images: true, documents: true)

        // Then
        XCTAssertNil(inputs)
        XCTAssertTrue(contents.hasText)
        XCTAssertEqual(contents.text, "https://example.com/cat")
    }

    func test_load_nothingPasteable_leavesPasteUnattached() async throws {
        // Given
        let contents = await SystemPasteboardContents.load(from: [])

        // When / Then
        XCTAssertNil(paste(contents, images: true, documents: true))
        XCTAssertFalse(contents.hasText)
    }

    // MARK: - Claiming a paste

    func test_claimsPaste_files_claimsPaste() throws {
        // Given
        let handler = AttachmentRecorder().handler(images: true, documents: true)
        let paper = try write(Data("%PDF-1.7".utf8), to: try temporaryDirectory().appending(path: "paper.pdf"))
        let pasteboard = try pasteboard([[UTType.fileURL.identifier: paper]])

        // Then
        XCTAssertTrue(handler.claimsPaste(on: pasteboard))
    }

    func test_claimsPaste_imageOnly_claimsPaste() throws {
        // Given
        let handler = AttachmentRecorder().handler(images: true, documents: false)
        let pasteboard = try pasteboard([[UTType.png.identifier: Data([5])]])

        // Then
        XCTAssertTrue(handler.claimsPaste(on: pasteboard))
    }

    func test_claimsPaste_pdfOnly_claimsPaste() throws {
        // Given
        let handler = AttachmentRecorder().handler(images: false, documents: true)
        let pasteboard = try pasteboard([[UTType.pdf.identifier: Data("%PDF".utf8)]])

        // Then
        XCTAssertTrue(handler.claimsPaste(on: pasteboard))
    }

    func test_claimsPaste_text_leavesPasteToTextView() throws {
        // Given
        let handler = AttachmentRecorder().handler(images: true, documents: true)
        let pasteboard = try pasteboard([[UTType.plainText.identifier: "notes"]])

        // Then
        XCTAssertFalse(handler.claimsPaste(on: pasteboard))
    }

    func test_claimsPaste_imageWithText_leavesPasteToTextView() throws {
        // Given
        let handler = AttachmentRecorder().handler(images: true, documents: true)
        let pasteboard = try pasteboard([
            [UTType.png.identifier: Data([5]), UTType.plainText.identifier: "https://example.com/cat"]
        ])

        // Then
        XCTAssertFalse(handler.claimsPaste(on: pasteboard))
    }

    func test_claimsPaste_attachmentsNotAllowed_leavesPasteToTextView() throws {
        // Given
        let handler = AttachmentRecorder().handler(images: false, documents: false)
        let pasteboard = try pasteboard([[UTType.png.identifier: Data([5])]])

        // Then
        XCTAssertFalse(handler.claimsPaste(on: pasteboard))
    }

    // MARK: - Pasting

    func test_paste_image_attachesIt() async throws {
        // Given
        let recorder = AttachmentRecorder()
        let handler = recorder.handler(images: true, documents: true)

        // When
        await handler.paste(from: [image(Data([5]))])

        // Then
        let values = try await load(try XCTUnwrap(recorder.inputs))
        XCTAssertEqual(values, [.init(data: Data([5]), fileName: "Pasted Image.png", type: .image)])
    }

    func test_paste_copiedFile_attachesSupportedFilesAndSkipsOthers() async throws {
        // Given
        let directory = try temporaryDirectory()
        let screenshot = try write(Data([1]), to: directory.appending(path: "shot.PNG"))
        let notes = try write(Data([2]), to: directory.appending(path: "notes.txt"))
        let paper = try write(Data([3]), to: directory.appending(path: "paper.pdf"))
        let recorder = AttachmentRecorder()
        let handler = recorder.handler(images: true, documents: true)

        // When
        await handler.paste(from: [notes, screenshot, paper].map(file))

        // Then
        let values = try await load(try XCTUnwrap(recorder.inputs))
        XCTAssertEqual(values, [
            .init(data: Data([1]), fileName: "shot.PNG", type: .image),
            .init(data: Data([3]), fileName: "paper.pdf", type: .pdf)
        ])
    }

    func test_paste_unsupportedFile_appendsItsText() async throws {
        // Given
        let directory = try temporaryDirectory()
        let notes = try write(Data([2]), to: directory.appending(path: "notes.txt"))
        var pastedText: String?
        let handler = ChatComposerPasteHandler(
            canAttachImages: true,
            canAttachDocuments: true,
            onItems: { _ in XCTFail("A text file is not attached") },
            onText: { pastedText = $0 }
        )
        let provider = file(notes)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) {
            $0(Data("notes.txt".utf8), nil)
            return nil
        }

        // When
        await handler.paste(from: [provider])

        // Then
        XCTAssertEqual(pastedText, "notes.txt")
    }
}

// MARK: - Helpers

private extension ChatComposerPasteTests {
    /// A pasteboard of this test's own, so one test's clipboard never leaks into the next.
    func pasteboard(_ items: [[String: Any]] = []) throws -> UIPasteboard {
        let pasteboard = try XCTUnwrap(UIPasteboard(name: .init("ChatComposerPasteTests-\(UUID().uuidString)"), create: true))
        pasteboard.setItems(items)
        addTeardownBlock { pasteboard.items = [] }
        return pasteboard
    }

    func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func paste(
        _ contents: some ChatPasteboardContents,
        images: Bool,
        documents: Bool
    ) -> [ChatViewModel.AttachmentInput]? {
        ChatPasteboard.inputs(from: contents, canAttachImages: images, canAttachDocuments: documents)
    }

    struct LoadedFile: Equatable {
        let data: Data
        let fileName: String
        let type: ChatMessage.AttachmentType
    }

    func load(_ inputs: [ChatViewModel.AttachmentInput]) async throws -> [LoadedFile] {
        var files: [LoadedFile] = []
        for input in inputs {
            guard case .file(let data, let fileName, let type) = try await input.load() else {
                XCTFail("Expected a file input")
                continue
            }
            files.append(LoadedFile(data: data, fileName: fileName, type: type))
        }
        return files
    }

    func image(_ data: Data, text: String? = nil) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        if let text {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) {
                $0(Data(text.utf8), nil)
                return nil
            }
        }
        return provider
    }

    func pdf(_ data: Data) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.pdf.identifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    func file(_ url: URL) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = url.lastPathComponent
        provider.registerFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            completion(url, true, nil)
            return nil
        }
        return provider
    }

    func write(_ data: Data, to url: URL) throws -> URL {
        try data.write(to: url)
        return url
    }
}
#endif

@MainActor
private final class AttachmentRecorder {
    private(set) var inputs: [ChatViewModel.AttachmentInput]?

    func handler(images: Bool, documents: Bool) -> ChatComposerPasteHandler {
        ChatComposerPasteHandler(
            canAttachImages: images,
            canAttachDocuments: documents,
            onItems: { [self] in inputs = $0 },
            onText: { _ in }
        )
    }
}
