//
//  KagentChatDisplayItem.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// One item the kagent transcript shows: a block, or a run of tool rows folded into one group so
/// an agent that runs many tools in a row does not fill the chat with them.
nonisolated enum KagentChatDisplayItem: Equatable, Identifiable, Sendable {
    case block(KagentChatBlock)
    /// Two or more tool rows with nothing between them. The group takes its first row's id, so it
    /// keeps its identity, and whether it is expanded, as more calls join it.
    case toolGroup(id: String, rows: [KagentChatToolRow])

    var id: String {
        switch self {
        case .block(let block): block.id
        case .toolGroup(let id, _): id
        }
    }

    /// The blocks in order, with each run of two or more consecutive tool rows folded into a group.
    static func items(for blocks: [KagentChatBlock]) -> [KagentChatDisplayItem] {
        var items: [KagentChatDisplayItem] = []
        var run: [KagentChatToolRow] = []

        func closeRun() {
            if let first = run.first {
                items.append(run.count == 1 ? .block(.tool(first)) : .toolGroup(id: first.id, rows: run))
            }
            run = []
        }

        for block in blocks {
            if case .tool(let row) = block {
                run.append(row)
            } else {
                closeRun()
                items.append(.block(block))
            }
        }
        closeRun()
        return items
    }
}
