//
//  Notification.Name.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 03/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

extension Notification.Name {
    /// Posted after the user confirms a full app data reset.
    /// ChatViewModel and ModelsViewModel observe this to reload their state.
    static let appDataDidReset = Notification.Name("openclient.appDataDidReset")
    /// Posted whenever a conversation is persisted (message sent, updated, etc.).
    /// ConversationListViewModel observes this to reload the list without recreating views.
    /// Post it with `postConversationDidUpdate(_:)` when a single chat changed. Without an id it
    /// means that anything may have changed.
    nonisolated static let conversationDidUpdate = Notification.Name("openclient.conversationDidUpdate")
    nonisolated static let chatDraftsDidChange = Notification.Name("openclient.chatDraftsDidChange")
    nonisolated static let chatDraftDidChangeLocally = Notification.Name("openclient.chatDraftDidChangeLocally")
    nonisolated static let promptTemplatesDidChangeExternally = Notification.Name(
        "openclient.promptTemplatesDidChangeExternally"
    )
    nonisolated static let cloudSyncIntentDidChange = Notification.Name("openclient.cloudSyncIntentDidChange")
    nonisolated static let serverConfigurationDidChange = Notification.Name(
        "openclient.serverConfigurationDidChange"
    )
    nonisolated static let mcpToolSettingsDidChange = Notification.Name(
        "openclient.mcpToolSettingsDidChange"
    )
    nonisolated static let personalMCPConfigurationsDidChange = Notification.Name(
        "openclient.personalMCPConfigurationsDidChange"
    )
    nonisolated static let skillSettingsDidChange = Notification.Name(
        "openclient.skillSettingsDidChange"
    )
    nonisolated static let builtInToolSettingsDidChange = Notification.Name(
        "openclient.builtInToolSettingsDidChange"
    )
    nonisolated static let chatModelConfigurationDidChange = Notification.Name(
        "openclient.chatModelConfigurationDidChange"
    )
    nonisolated static let customizationModelDidChange = Notification.Name(
        "openclient.customizationModelDidChange"
    )
    nonisolated static let a2aAgentDidDelete = Notification.Name("openclient.a2aAgentDidDelete")
}

nonisolated extension NotificationCenter {
    private static let conversationIDKey = "conversationID"

    /// Says that this one chat was saved or removed, and no other. A list that already shows the
    /// change names itself as the sender, so that only the lists of other windows read the chat.
    func postConversationDidUpdate(_ conversationID: UUID, from sender: AnyObject? = nil) {
        post(name: .conversationDidUpdate, object: sender, userInfo: [Self.conversationIDKey: conversationID])
    }

    /// The chat a `.conversationDidUpdate` is about, or `nil` when it may be about any.
    static func updatedConversationID(in notification: Notification) -> UUID? {
        notification.userInfo?[conversationIDKey] as? UUID
    }
}
