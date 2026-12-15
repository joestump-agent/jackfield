//
//  SyntaxHighlightedCode.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Highlightr
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Verbatim monospaced text with syntax colors. Without a language, only JSON objects and arrays are highlighted.
struct SyntaxHighlightedCode: View {
    // MARK: - Properties

    let code: String
    let language: String?
    @ScaledMetric private var fontSize: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    // MARK: - Init

    init(
        code: String,
        language: String? = nil,
        fontSize: CGFloat = 12,
        relativeTo textStyle: Font.TextStyle = .caption
    ) {
        self.code = code
        self.language = language
        _fontSize = ScaledMetric(wrappedValue: fontSize, relativeTo: textStyle)
    }

    // MARK: - View

    var body: some View {
        Text(SyntaxHighlighting.attributedString(
            for: code,
            language: language,
            fontSize: fontSize,
            isDark: colorScheme == .dark
        ))
        .textSelection(.enabled)
    }
}

// MARK: - Highlighting

/// Highlights code on the main actor with Highlightr, falling back to plain text whenever highlighting is not
/// possible or would alter a single character of the source.
@MainActor
enum SyntaxHighlighting {
    /// Highlighting is synchronous, so longer text is shown plain.
    static let maximumCharacters = 30_000

    private static let lightTheme = "xcode"
    private static let darkTheme = "atom-one-dark"
    private static let colorKey = NSAttributedString.Key("NSColor")
    private static let fontKey = NSAttributedString.Key("NSFont")
    private static let languageAliases = [
        "c++": "cpp", "cs": "csharp", "golang": "go", "js": "javascript", "kt": "kotlin",
        "objc": "objectivec", "py": "python", "rb": "ruby", "rs": "rust",
        "sh": "bash", "ts": "typescript", "yml": "yaml", "zsh": "bash"
    ]

    private static let highlighter = Highlightr()
    private static var supportedLanguages: Set<String> = []
    private static var currentTheme: String?
    private static let cache: NSCache<NSString, NSAttributedString> = {
        let cache = NSCache<NSString, NSAttributedString>()
        cache.countLimit = 60
        return cache
    }()

    static func attributedString(
        for code: String,
        language: String?,
        fontSize: CGFloat,
        isDark: Bool
    ) -> AttributedString {
        let font = monospacedFont(size: fontSize)
        guard code.count <= maximumCharacters, let highlighter else {
            return plainString(code, font: font)
        }
        let language = resolvedLanguage(for: code, explicit: language, using: highlighter)
        guard let language else {
            return plainString(code, font: font)
        }
        guard let highlighted = highlightedString(
            code: code,
            language: language,
            isDark: isDark,
            using: highlighter
        ) else {
            return plainString(code, font: font)
        }
        return restyled(highlighted, font: font)
    }

    // MARK: - Private

    private static func resolvedLanguage(
        for code: String,
        explicit language: String?,
        using highlighter: Highlightr
    ) -> String? {
        if supportedLanguages.isEmpty {
            supportedLanguages = Set(highlighter.supportedLanguages())
        }
        let detectedLanguage = MCPDisplayText.isJSON(code) ? "json" : nil
        let requested = language ?? detectedLanguage
        guard let requested else { return nil }
        let candidate = languageAliases[requested.lowercased()] ?? requested.lowercased()
        return supportedLanguages.contains(candidate) ? candidate : nil
    }

    private static func highlightedString(
        code: String,
        language: String,
        isDark: Bool,
        using highlighter: Highlightr
    ) -> NSAttributedString? {
        let theme = isDark ? darkTheme : lightTheme
        let key = "\(theme)|\(language)|\(code)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        if currentTheme != theme {
            guard highlighter.setTheme(to: theme) else { return nil }
            currentTheme = theme
        }
        highlighter.ignoreIllegals = true
        // Tool text is untrusted, so it is only shown highlighted when the highlighter returns it unchanged.
        guard let result = highlighter.highlight(code, as: language) else { return nil }
        let highlighted = NSMutableAttributedString(attributedString: result)
        // highlight.js terminates its output with a newline that the source does not contain.
        if highlighted.string == code + "\n" {
            highlighted.deleteCharacters(in: NSRange(location: highlighted.length - 1, length: 1))
        }
        guard highlighted.string == code else { return nil }
        cache.setObject(highlighted, forKey: key)
        return highlighted
    }

    // MARK: - Styling

    /// Highlightr stores its colors and fonts under the raw AppKit key names, which SwiftUI does not read.
    private static func restyled(_ highlighted: NSAttributedString, font: PlatformFont) -> AttributedString {
        var result = AttributedString()
        let source = NSAttributedString(attributedString: highlighted)
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { attributes, range, _ in
            var slice = AttributedString(source.attributedSubstring(from: range).string)
            if let color = attributes[colorKey] as? PlatformColor {
                slice.foregroundColor = Color(color)
            }
            let weight: Font.Weight = (attributes[fontKey] as? PlatformFont).map(isBold) == true ? .bold : .regular
            slice.font = .system(size: font.pointSize, weight: weight, design: .monospaced)
            result += slice
        }
        return result
    }

    private static func plainString(_ code: String, font: PlatformFont) -> AttributedString {
        AttributedString(NSAttributedString(string: code, attributes: [.font: font]))
    }

    private static func monospacedFont(size: CGFloat) -> PlatformFont {
        PlatformFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}

#if canImport(UIKit)
private typealias PlatformFont = UIFont
private typealias PlatformColor = UIColor

private func isBold(_ font: PlatformFont) -> Bool {
    font.fontDescriptor.symbolicTraits.contains(.traitBold)
}
#elseif canImport(AppKit)
private typealias PlatformFont = NSFont
private typealias PlatformColor = NSColor

private func isBold(_ font: PlatformFont) -> Bool {
    font.fontDescriptor.symbolicTraits.contains(.bold)
}
#endif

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
