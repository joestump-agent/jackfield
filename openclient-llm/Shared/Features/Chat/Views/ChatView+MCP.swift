//
//  ChatView+MCP.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 25/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import TipKit

extension ChatView {
    @ViewBuilder
    func mcpToolsSheet() -> some View {
        if let modelViewModel = session.modelViewModel {
            MCPToolsSheet(viewModel: modelViewModel, isPresented: $showMCPSheet)
                #if os(macOS)
                .frame(minWidth: 500, maxWidth: 500, minHeight: 460, maxHeight: 460)
                #endif
        }
    }
}
