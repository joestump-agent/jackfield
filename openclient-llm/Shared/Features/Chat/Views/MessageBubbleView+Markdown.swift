//
//  MessageBubbleView+Markdown.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 21/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import SwiftUI

extension EnvironmentValues {
    /// Where the messages of a chat keep their rendered Markdown.
    @Entry var renderedMarkdownCache = RenderedMarkdownCache.shared
}

extension MessageBubbleView {
    @ViewBuilder
    var markdownContent: some View {
        if let content = formattedContent {
            VStack(alignment: .leading, spacing: 0) {
                // Finished blocks stay the same views when the reply ends, so nothing but the tail changes then.
                MarkdownBlocksView(
                    markdown: content.finished,
                    blocksRemoteImages: blocksRemoteImages || message.generatedOnDevice == true,
                    onLayoutChanged: onLayoutChanged
                )
                .equatable()
                if isStreaming, showsTail(of: content) {
                    streamingTail(content.tail)
                        .padding(.top, content.finished.followingSpacing)
                }
            }
        } else {
            Text(verbatim: message.content)
                .textSelection(.enabled)
                .task(id: message.content) {
                    await renderMarkdownIfNeeded()
                }
        }
    }

    /// Reads the finished reply out, unless something else is being read. While it streams its text is there to be
    /// read, but is not announced piece by piece.
    func announceReply() {
        guard !message.content.isEmpty, !message.isInterruptedResponse else { return }
        var announcement = AttributedString(message.content)
        announcement.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(announcement).post()
    }
}

private extension MessageBubbleView {
    func streamingTail(_ tail: String) -> some View {
        Text("\(Text(verbatim: tail))\(Text(verbatim: " █").foregroundColor(.primary))")
            .accessibilityLabel(Text(verbatim: tail))
            .accessibilityValue(String(localized: "Generating response"))
            .textSelection(.enabled)
    }

    /// A tail of nothing but line ends is not shown: its lines would go away again with the block that follows.
    func showsTail(of content: StreamingMarkdown.Content) -> Bool {
        content.finished.blocks.isEmpty || !content.tail.allSatisfy(\.isWhitespace)
    }

    /// The message as formatted blocks, `nil` while a complete message has to show as plain text.
    var formattedContent: StreamingMarkdown.Content? {
        guard !isStreaming else { return streamingMarkdown.update(with: message.content) }
        let markdown = renderedMarkdown.source == message.content ? renderedMarkdown : completeMarkdown
        guard let markdown, !markdown.blocks.isEmpty else { return nil }
        return .init(finished: markdown)
    }

    var completeMarkdown: RenderedMarkdown? {
        if let cached = markdownCache.cachedMarkdown(for: message.id, source: message.content) { return cached }
        if let markdown = streamingMarkdown.finish(with: message.content) {
            markdownCache.insert(markdown, for: message.id)
            return markdown
        }
        return markdownCache.markdown(for: message.id, source: message.content)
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
}
