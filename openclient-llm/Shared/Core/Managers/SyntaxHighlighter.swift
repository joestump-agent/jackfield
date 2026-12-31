//
//  SyntaxHighlighter.swift
//  openclient-llm
//
//  Created by Joe Stump on 30/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import Highlightr
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - CodeHighlightRequest

/// Everything the colors of a code block depend on. The font size is not part of it: the view applies the font.
nonisolated struct CodeHighlightRequest: Hashable, Sendable {
    let code: String
    let language: String?
    let isDark: Bool
}

// MARK: - CodeHighlightEngine

/// Colors code synchronously. An engine is created and used only by the `SyntaxHighlighter` that owns it.
nonisolated protocol CodeHighlightEngine: AnyObject {
    func highlight(_ request: CodeHighlightRequest) -> AttributedString?
}

// MARK: - SyntaxHighlighter

/// Highlights code off the main actor and caches the finished text.
///
/// The actor owns one JavaScript context for its whole life. It runs on its own serial queue because highlighting a
/// long block is one uninterruptible call, which would otherwise hold a thread of the shared concurrency pool.
actor SyntaxHighlighter {
    // MARK: - Properties

    static let shared = SyntaxHighlighter()
    /// Longer text is shown plain.
    static let maximumCharacters = 30_000
    static let defaultCacheLimit = 32 * 1_024 * 1_024

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    private let queue = DispatchSerialQueue(
        label: "syntax-highlighter",
        qos: .userInitiated,
        autoreleaseFrequency: .workItem
    )
    private let cache: CodeHighlightCache
    private let makeEngine: @Sendable () -> any CodeHighlightEngine
    private lazy var engine = makeEngine()

    // MARK: - Init

    init(
        cacheLimit: Int = SyntaxHighlighter.defaultCacheLimit,
        makeEngine: @escaping @Sendable () -> any CodeHighlightEngine = { HighlightrEngine() }
    ) {
        cache = CodeHighlightCache(costLimit: cacheLimit)
        self.makeEngine = makeEngine
    }

    // MARK: - Highlighting

    /// The finished text when it is already cached. Does no highlighting or styling.
    nonisolated func cachedText(for request: CodeHighlightRequest) -> AttributedString? {
        cache.text(for: request)
    }

    /// The finished text, or `nil` when the code stays plain or the calling task was cancelled before its turn.
    func highlightedText(for request: CodeHighlightRequest) -> AttributedString? {
        if let cached = cache.text(for: request) { return cached }
        guard !Task.isCancelled,
              request.code.count <= Self.maximumCharacters,
              let text = engine.highlight(request) else { return nil }
        cache.insert(text, for: request)
        return text
    }
}

// MARK: - CodeHighlightCache

/// Finished texts, limited by their approximate size in bytes.
///
/// `@unchecked Sendable`: the only stored property is an immutable reference to an `NSCache`, which is documented as
/// safe to use from several threads without a lock, and its keys and values are immutable.
nonisolated private final class CodeHighlightCache: @unchecked Sendable {
    private final class Key: NSObject {
        let request: CodeHighlightRequest

        init(_ request: CodeHighlightRequest) {
            self.request = request
        }

        override var hash: Int { request.hashValue }

        override func isEqual(_ object: Any?) -> Bool {
            (object as? Key)?.request == request
        }
    }

    private final class Entry {
        let text: AttributedString

        init(_ text: AttributedString) {
            self.text = text
        }
    }

    /// Approximate memory of one styled run: its attributes and its place in the text's storage.
    private static let bytesPerRun = 256

    private let storage = NSCache<Key, Entry>()

    init(costLimit: Int) {
        storage.totalCostLimit = costLimit
    }

    func text(for request: CodeHighlightRequest) -> AttributedString? {
        storage.object(forKey: Key(request))?.text
    }

    func insert(_ text: AttributedString, for request: CodeHighlightRequest) {
        // The code is held twice: in the key and in the styled text.
        let cost = request.code.utf8.count * 2 + text.runs.count * Self.bytesPerRun
        storage.setObject(Entry(text), forKey: Key(request), cost: cost)
    }
}

// MARK: - HighlightrEngine

/// Highlights code with Highlightr, returning `nil` whenever highlighting is not possible or would alter a single
/// character of the source.
nonisolated final class HighlightrEngine: CodeHighlightEngine {
    // MARK: - Properties

    private static let lightTheme = "xcode"
    private static let darkTheme = "atom-one-dark"
    private static let colorKey = NSAttributedString.Key("NSColor")
    private static let fontKey = NSAttributedString.Key("NSFont")
    private static let languageAliases = [
        "c++": "cpp", "cs": "csharp", "golang": "go", "js": "javascript", "kt": "kotlin",
        "objc": "objectivec", "py": "python", "rb": "ruby", "rs": "rust",
        "sh": "bash", "ts": "typescript", "yml": "yaml", "zsh": "bash"
    ]

    private let highlighter: Highlightr?
    private let supportedLanguages: Set<String>
    private var currentTheme: String?

    // MARK: - Init

    init() {
        highlighter = Highlightr()
        highlighter?.ignoreIllegals = true
        supportedLanguages = Set(highlighter?.supportedLanguages() ?? [])
    }

    // MARK: - CodeHighlightEngine

    func highlight(_ request: CodeHighlightRequest) -> AttributedString? {
        let code = request.code
        guard let highlighter,
              let language = resolvedLanguage(for: request),
              setTheme(isDark: request.isDark, on: highlighter),
              let result = highlighter.highlight(code, as: language) else { return nil }
        // Tool text is untrusted, so it is only shown highlighted when the highlighter returns it unchanged.
        let highlighted = NSMutableAttributedString(attributedString: result)
        // highlight.js terminates its output with a newline that the source does not contain.
        if highlighted.string == code + "\n" {
            highlighted.deleteCharacters(in: NSRange(location: highlighted.length - 1, length: 1))
        }
        guard highlighted.string == code else { return nil }
        return styled(highlighted)
    }

    // MARK: - Private

    private func resolvedLanguage(for request: CodeHighlightRequest) -> String? {
        guard let requested = request.language else {
            return MCPDisplayText.isJSON(request.code) ? "json" : nil
        }
        let candidate = Self.languageAliases[requested.lowercased()] ?? requested.lowercased()
        return supportedLanguages.contains(candidate) ? candidate : nil
    }

    private func setTheme(isDark: Bool, on highlighter: Highlightr) -> Bool {
        let theme = isDark ? Self.darkTheme : Self.lightTheme
        guard currentTheme != theme else { return true }
        guard highlighter.setTheme(to: theme) else { return false }
        currentTheme = theme
        return true
    }

    /// Highlightr stores its colors and fonts under the raw AppKit key names, which SwiftUI does not read. The result
    /// carries colors and emphasis but no font, so it always takes the metrics of the view's font.
    private func styled(_ source: NSAttributedString) -> AttributedString {
        var result = AttributedString()
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { attributes, range, _ in
            var slice = AttributedString(source.attributedSubstring(from: range).string)
            if let color = attributes[Self.colorKey] as? PlatformColor {
                slice.foregroundColor = Color(color)
            }
            if let font = attributes[Self.fontKey] as? PlatformFont, isBold(font) {
                slice.inlinePresentationIntent = .stronglyEmphasized
            }
            result += slice
        }
        return result
    }
}

#if canImport(UIKit)
private typealias PlatformFont = UIFont
private typealias PlatformColor = UIColor

nonisolated private func isBold(_ font: PlatformFont) -> Bool {
    font.fontDescriptor.symbolicTraits.contains(.traitBold)
}
#elseif canImport(AppKit)
private typealias PlatformFont = NSFont
private typealias PlatformColor = NSColor

nonisolated private func isBold(_ font: PlatformFont) -> Bool {
    font.fontDescriptor.symbolicTraits.contains(.bold)
}
#endif
