//
//  MessageBubbleView+Markdown.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

extension EnvironmentValues {
    /// Where the messages of a chat keep their rendered Markdown.
    @Entry var renderedMarkdownCache = RenderedMarkdownCache.shared
}

extension MessageBubbleView {
    @ViewBuilder
    var markdownContent: some View {
        if let markdown = displayedMarkdown {
            blocksView(markdown)
        } else {
            unformattedMessageTextView
                .task(id: isStreaming ? nil : message.content) {
                    await renderMarkdownIfNeeded()
                }
        }
    }
}

private extension MessageBubbleView {
    var unformattedMessageTextView: some View {
        let text = Text(verbatim: message.content)
        let cursor = isStreaming
            ? Text(verbatim: " █").foregroundColor(.primary)
            : Text("")

        return Text("\(text)\(cursor)")
            .accessibilityLabel(Text(verbatim: message.content))
            .accessibilityValue(isStreaming ? String(localized: "Generating response") : "")
            .textSelection(.enabled)
    }

    /// The formatted message, `nil` while it has to show as plain text.
    var displayedMarkdown: RenderedMarkdown? {
        guard !isStreaming else { return nil }
        let markdown = renderedMarkdown.source == message.content
            ? renderedMarkdown
            : markdownCache.markdown(for: message.id, source: message.content)
        return markdown?.blocks.isEmpty == false ? markdown : nil
    }

    func blocksView(_ renderedMarkdown: RenderedMarkdown) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(renderedMarkdown.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let content):
                    inlineTextView(renderedMarkdown.attributedString(for: content))
                case .heading(let text, let level):
                    inlineTextView(renderedMarkdown.attributedString(for: text))
                        .font(headingFont(level))
                        .fontWeight(.semibold)
                case .codeBlock(let code, let language):
                    CodeBlockView(code: code, language: language)
                case .blockquote(let content):
                    BlockquoteView(content: content, inlineContent: renderedMarkdown.inlineContent)
                case .unorderedList(let items):
                    BulletedListView(items: items, inlineContent: renderedMarkdown.inlineContent)
                case .orderedList(let items):
                    NumberedListView(items: items, inlineContent: renderedMarkdown.inlineContent)
                case .horizontalRule:
                    HorizontalRuleView()
                case .table(let headers, let rows):
                    MarkdownTableView(
                        headers: headers,
                        rows: rows,
                        inlineContent: renderedMarkdown.inlineContent
                    )
                case .taskList(let items):
                    TaskListView(items: items, inlineContent: renderedMarkdown.inlineContent)
                case .image(let alt, let url):
                    if blocksRemoteImages || message.generatedOnDevice == true {
                        Label(alt.isEmpty ? String(localized: "Remote image blocked") : alt, systemImage: "photo")
                            .foregroundStyle(.secondary)
                    } else {
                        MarkdownImageView(alt: alt, urlString: url, onLayoutChanged: onLayoutChanged)
                    }
                case .footnote:
                    EmptyView()
                }
            }
            if !renderedMarkdown.footnotes.isEmpty {
                MarkdownFootnotesView(
                    footnotes: renderedMarkdown.footnotes,
                    inlineContent: renderedMarkdown.inlineContent
                )
            }
        }
    }

    func renderMarkdownIfNeeded() async {
        guard !isStreaming, !message.content.isEmpty else { return }
        let source = message.content
        guard renderedMarkdown.source != source else { return }
        guard let rendered = await MarkdownParser.renderConcurrently(source),
              !Task.isCancelled else { return }
        markdownCache.insert(rendered, for: message.id)
        renderedMarkdown = rendered
        onLayoutChanged?()
    }

    func inlineTextView(_ text: AttributedString) -> some View {
        MarkdownInlineText(text)
            .textSelection(.enabled)
    }

    func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title
        case 2: .title2
        case 3: .title3
        default: .headline
        }
    }
}
