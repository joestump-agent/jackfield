//
//  ChatComposerFocusTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI
import XCTest
@testable import openclient_llm

#if os(iOS)
/// Covers the composer's keyboard focus while SwiftUI updates it. A second owner of the focus hangs the main thread, so
/// a regression here shows as a test that never finishes.
@MainActor
final class ChatComposerFocusTests: XCTestCase {
    // MARK: - Properties

    private var window: UIWindow?
    private let model = ComposerModel()

    // MARK: - Setup

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    // MARK: - Tests

    func test_focus_textViewFocusedDuringUpdates_keepsFocus() async throws {
        // Given
        let textView = try hostComposer()

        // When
        let focused = expectFocus(true)
        model.updates += 1
        XCTAssertTrue(textView.becomeFirstResponder())
        model.updates += 1
        await fulfillment(of: [focused], timeout: 30)

        // Then
        XCTAssertTrue(textView.isFirstResponder)
    }

    func test_focus_textViewDismissedDuringUpdates_staysDismissed() async throws {
        // Given
        let textView = try hostComposer()
        let focused = expectFocus(true)
        XCTAssertTrue(textView.becomeFirstResponder())
        await fulfillment(of: [focused], timeout: 30)

        // When
        let dismissed = expectFocus(false)
        XCTAssertTrue(textView.resignFirstResponder())
        model.updates += 1
        await fulfillment(of: [dismissed], timeout: 30)

        // Then
        XCTAssertFalse(textView.isFirstResponder)
    }

    func test_focus_bindingChanges_movesTextViewFocus() async throws {
        // Given
        let textView = try hostComposer()

        // When
        let began = expectation(forNotification: UITextView.textDidBeginEditingNotification, object: textView)
        model.requestedFocus = true
        await fulfillment(of: [began], timeout: 30)

        // Then
        XCTAssertTrue(textView.isFirstResponder)

        // When
        let ended = expectation(forNotification: UITextView.textDidEndEditingNotification, object: textView)
        model.requestedFocus = false
        await fulfillment(of: [ended], timeout: 30)

        // Then
        XCTAssertFalse(textView.isFirstResponder)
    }
}

// MARK: - Private

private extension ChatComposerFocusTests {
    func hostComposer() throws -> ComposerTextView {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: HostedComposer(model: model))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        self.window = window
        return try XCTUnwrap(composerTextView(in: window))
    }

    func composerTextView(in view: UIView) -> ComposerTextView? {
        if let textView = view as? ComposerTextView { return textView }
        return view.subviews.lazy.compactMap { self.composerTextView(in: $0) }.first
    }

    func expectFocus(_ isFocused: Bool) -> XCTestExpectation {
        let expectation = expectation(description: "The binding reports focus \(isFocused)")
        model.onFocusChange = { if $0 == isFocused { expectation.fulfill() } }
        return expectation
    }
}

@MainActor
@Observable
private final class ComposerModel {
    var text = ""
    var updates = 0
    var requestedFocus = false
    @ObservationIgnored var onFocusChange: (Bool) -> Void = { _ in }
}

private struct HostedComposer: View {
    @Bindable var model: ComposerModel
    @FocusState private var isFocused: Bool

    var body: some View {
        let updates = model.updates
        ChatComposerField(text: $model.text, isFocused: $isFocused, onPaste: { _ in updates < 0 }, onSubmit: {})
            .onChange(of: model.requestedFocus) { _, requested in isFocused = requested }
            .onChange(of: isFocused) { _, focused in model.onFocusChange(focused) }
    }
}
#endif
