//
//  SyntaxHighlightedCode.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// Verbatim monospaced text with syntax colors. Without a language, only JSON objects and arrays are highlighted.
///
/// The code shows plain until its colors arrive. Colors never change the font, so the swap keeps the layout.
struct SyntaxHighlightedCode: View {
    // MARK: - Types

    /// Finished text with the request it belongs to, so that it is never shown for other code or another color scheme.
    struct Highlighted {
        let request: CodeHighlightRequest
        let text: AttributedString
    }

    // MARK: - Properties

    let code: String
    let language: String?
    private let highlighter: SyntaxHighlighter
    @ScaledMetric private var fontSize: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @State private var highlighted: Highlighted?

    // MARK: - Init

    init(
        code: String,
        language: String? = nil,
        fontSize: CGFloat = 12,
        relativeTo textStyle: Font.TextStyle = .caption,
        highlighter: SyntaxHighlighter = .shared
    ) {
        self.code = code
        self.language = language
        self.highlighter = highlighter
        _fontSize = ScaledMetric(wrappedValue: fontSize, relativeTo: textStyle)
    }

    // MARK: - View

    var body: some View {
        let request = CodeHighlightRequest(code: code, language: language, isDark: colorScheme == .dark)
        text(for: request)
            .font(.system(size: fontSize, design: .monospaced))
            .textSelection(.enabled)
            .task(id: request) {
                guard let text = await highlighter.highlightedText(for: request), !Task.isCancelled else { return }
                highlighted = Highlighted(request: request, text: text)
            }
    }

    // MARK: - Finished text

    /// The finished text for exactly `request`: the one the view holds, else a cached one, else `nil` for plain text.
    static func finishedText(
        for request: CodeHighlightRequest,
        held: Highlighted?,
        highlighter: SyntaxHighlighter
    ) -> AttributedString? {
        if let held, held.request == request { return held.text }
        return highlighter.cachedText(for: request)
    }
}

// MARK: - Private

private extension SyntaxHighlightedCode {
    func text(for request: CodeHighlightRequest) -> Text {
        guard let finished = Self.finishedText(for: request, held: highlighted, highlighter: highlighter) else {
            return Text(verbatim: code)
        }
        return Text(finished)
    }
}

#Preview("JSON") {
    ScrollView(.horizontal) {
        SyntaxHighlightedCode(code: #"{"query": "weather", "limit": 3, "active": true}"#, language: "json")
            .padding(8)
    }
    .payloadFieldStyle()
    .padding()
}

#Preview("Unknown Language And Plain Text") {
    VStack(alignment: .leading, spacing: 8) {
        SyntaxHighlightedCode(code: "let a = 1", language: "notalanguage")
        SyntaxHighlightedCode(code: "Overcast, 12 C")
    }
    .padding()
}
