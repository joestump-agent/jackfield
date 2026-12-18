//
//  KagentChatViewModel+Lifecycle.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// What the chat reflects of the lifecycle of the session it holds. The state arrives with the
/// session summary, from the chat list or from the history, so the chat asks nothing extra of the
/// server and the notice is whatever the listing last said.
extension KagentChatViewModel {
    /// Whether the open session refuses messages outright, so the chat withholds its composer
    /// rather than offer a send the server will reject. A chat with no session yet takes messages:
    /// its first one creates that session.
    var sessionRefusesMessages: Bool {
        session?.refusesMessages ?? false
    }

    /// The notice for a session that will not take a message, `nil` while the chat can talk to its
    /// session. Creating and suspended sessions get a chat-list badge but no chat notice: whether
    /// the server wakes one for a message is not settled yet, so their composer stays.
    var sessionLifecycleNotice: KagentSessionLifecycleNotice? {
        session?.lifecycleNotice
    }
}
