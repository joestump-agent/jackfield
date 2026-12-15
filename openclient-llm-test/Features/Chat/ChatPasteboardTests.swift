//
//  ChatPasteboardTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class ChatPasteboardTests: XCTestCase {
    // MARK: - Images

    func test_inputs_imageOnly_attachesPastedImage() async throws {
        // Given
        let contents = FakePasteboardContents(image: (Data([1, 2, 3]), "png"))

        // When
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: true))

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values, [.init(data: Data([1, 2, 3]), fileName: "Pasted Image.png", type: .image)])
    }

    func test_inputs_imageWithText_leavesPasteToTextField() {
        // Given
        let contents = FakePasteboardContents(hasText: true, image: (Data([1]), "png"))

        // When
        let inputs = paste(contents, images: true, documents: true)

        // Then
        XCTAssertNil(inputs)
        XCTAssertEqual(contents.imageReads, 0)
    }

    func test_inputs_imageWhenImagesNotAllowed_leavesPasteToTextField() {
        // Given
        let contents = FakePasteboardContents(image: (Data([1]), "png"))

        // When
        let inputs = paste(contents, images: false, documents: true)

        // Then
        XCTAssertNil(inputs)
    }

    func test_inputs_imageBytes_areCapturedBeforeLoading() async throws {
        // Given
        let contents = FakePasteboardContents(image: (Data([7]), "tiff"))
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: true))

        // When
        contents.image = (Data([9]), "png")

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values, [.init(data: Data([7]), fileName: "Pasted Image.tiff", type: .image)])
    }

    // MARK: - Documents

    func test_inputs_pdfOnly_attachesPastedDocument() async throws {
        // Given
        let contents = FakePasteboardContents(pdf: Data([4]))

        // When
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: true))

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values, [.init(data: Data([4]), fileName: "Pasted Document.pdf", type: .pdf)])
    }

    func test_inputs_pdfWhenDocumentsNotAllowed_leavesPasteToTextField() {
        // Given
        let contents = FakePasteboardContents(pdf: Data([4]))

        // When
        let inputs = paste(contents, images: true, documents: false)

        // Then
        XCTAssertNil(inputs)
    }

    // MARK: - File URLs

    func test_inputs_copiedFiles_attachSupportedFilesInOrderAndSkipOthers() async throws {
        // Given
        let directory = try temporaryDirectory()
        let image = try write(Data([1]), to: directory.appending(path: "shot.PNG"))
        let notes = try write(Data([2]), to: directory.appending(path: "notes.txt"))
        let pdf = try write(Data([3]), to: directory.appending(path: "paper.pdf"))
        // Finder also offers the file name as text and the icon as an image; the files win.
        let contents = FakePasteboardContents(
            fileURLs: [image, notes, pdf],
            hasText: true,
            image: (Data([0]), "tiff")
        )

        // When
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: true))

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values, [
            .init(data: Data([1]), fileName: "shot.PNG", type: .image),
            .init(data: Data([3]), fileName: "paper.pdf", type: .pdf)
        ])
        XCTAssertEqual(contents.imageReads, 0)
    }

    func test_inputs_copiedFilesRespectPermissions() async throws {
        // Given
        let directory = try temporaryDirectory()
        let image = try write(Data([1]), to: directory.appending(path: "shot.jpg"))
        let pdf = try write(Data([3]), to: directory.appending(path: "paper.pdf"))
        let contents = FakePasteboardContents(fileURLs: [image, pdf])

        // When
        let inputs = try XCTUnwrap(paste(contents, images: true, documents: false))

        // Then
        let values = try await load(inputs)
        XCTAssertEqual(values.map(\.fileName), ["shot.jpg"])
    }

    func test_inputs_onlyUnsupportedFiles_leavesPasteToTextField() throws {
        // Given
        let directory = try temporaryDirectory()
        let notes = try write(Data([2]), to: directory.appending(path: "notes.txt"))
        let contents = FakePasteboardContents(fileURLs: [notes], hasText: true, image: (Data([0]), "tiff"))

        // When
        let inputs = paste(contents, images: true, documents: true)

        // Then
        XCTAssertNil(inputs)
    }

    // MARK: - Text and empty

    func test_inputs_textOnlyOrEmpty_leavesPasteToTextField() {
        XCTAssertNil(paste(FakePasteboardContents(hasText: true), images: true, documents: true))
        XCTAssertNil(paste(FakePasteboardContents(), images: true, documents: true))
    }
}

// MARK: - Helpers

private extension ChatPasteboardTests {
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

    func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func write(_ data: Data, to url: URL) throws -> URL {
        try data.write(to: url)
        return url
    }
}

private final class FakePasteboardContents: ChatPasteboardContents {
    let fileURLs: [URL]
    let hasText: Bool
    var image: (data: Data, fileExtension: String)?
    let pdf: Data?
    private(set) var imageReads = 0

    init(
        fileURLs: [URL] = [],
        hasText: Bool = false,
        image: (data: Data, fileExtension: String)? = nil,
        pdf: Data? = nil
    ) {
        self.fileURLs = fileURLs
        self.hasText = hasText
        self.image = image
        self.pdf = pdf
    }

    func imageData() -> (data: Data, fileExtension: String)? {
        imageReads += 1
        return image
    }

    func pdfData() -> Data? { pdf }
}
