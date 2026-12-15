//
//  ChatViewModelTests+Paste.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
extension ChatViewModelTests {
    func test_send_itemsPasted_stagesPreparedImageAndKeepsDraft() async throws {
        // Given
        sut.state = .loaded(.init(inputText: "Describe this", selectedModel: LLMModel(id: "chat")))
        let prepared = Data([0xFF, 0xD8, 0xFF])
        mockPrepareImageAttachment.result = .success(PreparedImageAttachment(
            data: prepared, fileName: "Pasted Image.jpg", mimeType: "image/jpeg"
        ))
        let contents = PastedImage(data: Data([0x01]))
        let inputs = try XCTUnwrap(
            ChatPasteboard.inputs(from: contents, canAttachImages: true, canAttachDocuments: true)
        )

        // When
        sut.send(.itemsPasted(inputs))
        await waitForAttachmentTask(try XCTUnwrap(sut.attachmentPreparationTask))

        // Then
        guard case .loaded(let state) = sut.state else { return XCTFail("Expected loaded state") }
        let attachment = try XCTUnwrap(state.pendingAttachments.first)
        XCTAssertEqual(state.pendingAttachments.count, 1)
        XCTAssertEqual(attachment.transientData, prepared)
        XCTAssertEqual(attachment.fileName, "Pasted Image.jpg")
        XCTAssertEqual(state.inputText, "Describe this")
        XCTAssertFalse(state.isPreparingAttachment)
    }
}

private struct PastedImage: ChatPasteboardContents {
    let data: Data
    var fileURLs: [URL] { [] }
    var hasText: Bool { false }
    func imageData() -> (data: Data, fileExtension: String)? { (data, "tiff") }
    func pdfData() -> Data? { nil }
}
