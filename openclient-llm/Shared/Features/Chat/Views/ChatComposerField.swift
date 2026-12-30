//
//  ChatComposerField.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The text entry every chat composer shares, whichever chat provider it sends to. It grows up to five lines; Return
/// sends, and on macOS Shift-Return inserts a newline. A composer adds its own controls around it.
struct ChatComposerField: View {
    // MARK: - Properties

    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    /// Asks whether a paste is the composer's to attach rather than the text field's to insert; `perform` starts the
    /// attaching, and without it the answer only says whether Paste should be offered.
    var onPaste: ((_ perform: Bool) -> Bool)?
    let onSubmit: () -> Void

    // MARK: - View

    var body: some View {
        field
            .textSelection(.enabled)
            .focused($isFocused)
#if os(macOS)
            .onKeyPress(keys: [.return]) { press in
                guard press.modifiers == .shift else { return .ignored }
                let newline = #selector(NSStandardKeyBindingResponding.insertNewlineIgnoringFieldEditor(_:))
                NSApp.sendAction(newline, to: nil, from: nil)
                return .handled
            }
#endif
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityLabel(String(localized: "Message"))
    }

    @ViewBuilder private var field: some View {
#if os(iOS)
        ChatComposerTextView(text: $text, isFocused: $isFocused, onPaste: onPaste, onSubmit: onSubmit)
#else
        TextField(String(localized: "Message..."), text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1...5)
            .onSubmit(onSubmit)
#endif
    }
}

#if os(iOS)
/// The composer's text entry on iOS. SwiftUI's text field offers no way to see a paste before it inserts text, and a
/// paste of an image or a file inserts nothing, so this text view claims such a paste for the composer first.
struct ChatComposerTextView: UIViewRepresentable {
    // MARK: - Properties

    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    let onPaste: ((Bool) -> Bool)?
    let onSubmit: () -> Void

    // MARK: - UIViewRepresentable

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isFocused: $isFocused, onSubmit: onSubmit)
    }

    func makeUIView(context: Context) -> ComposerTextView {
        let view = ComposerTextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textColor = .label
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.returnKeyType = .send
        view.placeholder = String(localized: "Message...")
        return view
    }

    func updateUIView(_ view: ComposerTextView, context: Context) {
        view.onPaste = onPaste
        view.placeholder = String(localized: "Message...")
        if view.text != text {
            view.text = text
        }
        view.fitHeight()
        view.isPlaceholderHidden = !text.isEmpty
        if isFocused != view.isFirstResponder {
            if isFocused {
                view.becomeFirstResponder()
            } else {
                view.resignFirstResponder()
            }
        }
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, UITextViewDelegate {
        let text: Binding<String>
        let isFocused: FocusState<Bool>.Binding
        let onSubmit: () -> Void

        init(text: Binding<String>, isFocused: FocusState<Bool>.Binding, onSubmit: @escaping () -> Void) {
            self.text = text
            self.isFocused = isFocused
            self.onSubmit = onSubmit
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
            guard let view = textView as? ComposerTextView else { return }
            view.isPlaceholderHidden = !textView.text.isEmpty
            view.fitHeight()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n" else { return true }
            onSubmit()
            return false
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            isFocused.wrappedValue = true
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            isFocused.wrappedValue = false
        }
    }
}

/// A text view that asks the composer to claim a paste before inserting it, and offers Paste for a clipboard the
/// text view alone could not insert.
final class ComposerTextView: UITextView {
    static let lineLimit: CGFloat = 5

    var onPaste: ((Bool) -> Bool)?
    var placeholder = "" {
        didSet { placeholderLabel.text = placeholder }
    }
    var isPlaceholderHidden = false {
        didSet { placeholderLabel.isHidden = isPlaceholderHidden }
    }
    private let placeholderLabel = UILabel()
    private lazy var heightConstraint = heightAnchor.constraint(equalToConstant: 44)

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.font = font
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            heightConstraint,
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Sizes the view to its text, up to the composer's line limit, and scrolls what no longer fits.
    func fitHeight() {
        guard bounds.width > 0 else { return }
        let height = sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height
        let maximum = Self.lineLimit * (font?.lineHeight ?? 0)
        heightConstraint.constant = min(max(height, 44), maximum)
        isScrollEnabled = height > maximum
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitHeight()
    }

    override var font: UIFont? {
        didSet { placeholderLabel.font = font }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), let onPaste, onPaste(false) {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if onPaste?(true) == true { return }
        super.paste(sender)
    }
}
#endif

// MARK: - Buttons

/// The composer's Send button. A composer that keeps it on screen without text passes `isEnabled`.
struct ChatComposerSendButton: View {
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.title2)
                .foregroundStyle(isEnabled ? Color.appAccent : .secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(String(localized: "Send"))
        .transition(.scale.combined(with: .opacity))
    }
}

/// The composer's Stop button, which ends the response under way.
struct ChatComposerStopButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "stop.circle.fill")
                .font(.title2)
                .foregroundStyle(.red)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Stop"))
        .transition(.scale.combined(with: .opacity))
    }
}

// MARK: - Surface

extension View {
    /// The glass surface every chat composer sits on, inset from the column's edges and from the bottom.
    func chatComposerSurface() -> some View {
        glassEffect(.regular, in: .rect(cornerRadius: 25))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
    }
}
