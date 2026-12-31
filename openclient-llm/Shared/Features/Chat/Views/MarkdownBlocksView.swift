//
//  MarkdownBlocksView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

/// Rendered Markdown, drawn again only when it changes: the text of a reply that streams grows below it.
struct MarkdownBlocksView: View, Equatable {
    // MARK: - Properties

    static let spacing: CGFloat = 8

    let markdown: RenderedMarkdown
    let blocksRemoteImages: Bool
    let onLayoutChanged: (() -> Void)?

    static func == (lhs: MarkdownBlocksView, rhs: MarkdownBlocksView) -> Bool {
        // What a text renders to depends on nothing but the text.
        lhs.markdown.source == rhs.markdown.source && lhs.blocksRemoteImages == rhs.blocksRemoteImages
            && (lhs.onLayoutChanged == nil) == (rhs.onLayoutChanged == nil)
    }

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            ForEach(Array(markdown.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let content):
                    inlineTextView(markdown.attributedString(for: content))
                case .heading(let text, let level):
                    inlineTextView(markdown.attributedString(for: text))
                        .font(headingFont(level))
                        .fontWeight(.semibold)
                case .codeBlock(let code, let language):
                    CodeBlockView(code: code, language: language)
                case .blockquote(let content):
                    BlockquoteView(content: content, inlineContent: markdown.inlineContent)
                case .unorderedList(let items):
                    BulletedListView(items: items, inlineContent: markdown.inlineContent)
                case .orderedList(let items):
                    NumberedListView(items: items, inlineContent: markdown.inlineContent)
                case .horizontalRule:
                    HorizontalRuleView()
                case .table(let headers, let rows):
                    MarkdownTableView(
                        headers: headers,
                        rows: rows,
                        inlineContent: markdown.inlineContent
                    )
                case .taskList(let items):
                    TaskListView(items: items, inlineContent: markdown.inlineContent)
                case .image(let alt, let url):
                    if blocksRemoteImages {
                        Label(alt.isEmpty ? String(localized: "Remote image blocked") : alt, systemImage: "photo")
                            .foregroundStyle(.secondary)
                    } else {
                        MarkdownImageView(alt: alt, urlString: url, onLayoutChanged: onLayoutChanged)
                    }
                case .footnote:
                    EmptyView()
                }
            }
            if !markdown.footnotes.isEmpty {
                MarkdownFootnotesView(
                    footnotes: markdown.footnotes,
                    inlineContent: markdown.inlineContent
                )
            }
        }
    }

    // MARK: - Private

    private func inlineTextView(_ text: AttributedString) -> some View {
        MarkdownInlineText(text)
            .textSelection(.enabled)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title
        case 2: .title2
        case 3: .title3
        default: .headline
        }
    }
}

extension RenderedMarkdown {
    /// The space between these blocks and the text that follows. A paragraph goes on in it, blank lines included.
    var followingSpacing: CGFloat {
        switch blocks.last {
        case .text, nil: 0
        default: MarkdownBlocksView.spacing
        }
    }
}
