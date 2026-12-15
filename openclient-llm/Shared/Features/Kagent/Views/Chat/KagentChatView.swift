//
//  KagentChatView.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI

/// The conversation with one kagent agent. Placeholder until agent chat (#86) replaces its body.
struct KagentChatView: View {
    let agent: KagentAgentSummary
    var session: KagentSessionSummary? = nil

    var body: some View {
        ContentUnavailableView {
            Label(agent.name, systemImage: "person.2")
        } description: {
            Text("Chat coming in #86")
        }
    }
}
