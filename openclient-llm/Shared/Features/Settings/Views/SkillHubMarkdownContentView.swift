//
//  SkillHubMarkdownContentView.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

struct SkillHubMarkdownContentView: View {
    let content: String

    @State private var renderedMarkdown: RenderedMarkdown?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let renderedMarkdown {
                ForEach(Array(renderedMarkdown.blocks.enumerated()), id: \.offset) { _, block in
                    skillHubMarkdownBlockRow(block, renderedMarkdown: renderedMarkdown)
                }
                if !renderedMarkdown.footnotes.isEmpty {
                    MarkdownFootnotesView(
                        footnotes: renderedMarkdown.footnotes,
                        inlineContent: renderedMarkdown.inlineContent
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .task(id: content) {
            renderedMarkdown = await MarkdownParser.renderConcurrently(content)
        }
    }

    @ViewBuilder
    private func skillHubMarkdownBlockRow(
        _ block: MessageBlock,
        renderedMarkdown: RenderedMarkdown
    ) -> some View {
        switch block {
        case .text(let text):
            MarkdownInlineText(renderedMarkdown.attributedString(for: text))
        case .heading(let text, let level):
            MarkdownInlineText(renderedMarkdown.attributedString(for: text))
                .font(skillHubHeadingFont(level))
                .fontWeight(.semibold)
        case .codeBlock(let code, let language):
            CodeBlockView(code: code, language: language)
        case .blockquote(let text):
            BlockquoteView(content: text, inlineContent: renderedMarkdown.inlineContent)
        default:
            skillHubMarkdownExtendedBlockRow(block, renderedMarkdown: renderedMarkdown)
        }
    }

    @ViewBuilder
    private func skillHubMarkdownExtendedBlockRow(
        _ block: MessageBlock,
        renderedMarkdown: RenderedMarkdown
    ) -> some View {
        switch block {
        case .unorderedList(let items):
            BulletedListView(items: items, inlineContent: renderedMarkdown.inlineContent)
        case .orderedList(let items):
            NumberedListView(items: items, inlineContent: renderedMarkdown.inlineContent)
        case .horizontalRule:
            HorizontalRuleView()
        case .table(let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows, inlineContent: renderedMarkdown.inlineContent)
        case .taskList(let items):
            TaskListView(items: items, inlineContent: renderedMarkdown.inlineContent)
        case .image(let alt, let url):
            MarkdownImageView(alt: alt, urlString: url)
        case .footnote:
            EmptyView()
        case .text, .heading, .codeBlock, .blockquote:
            EmptyView()
        }
    }

    private func skillHubHeadingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title2
        case 2: .title3
        case 3: .headline
        default: .subheadline
        }
    }
}
