//
//  URLSchemeAction.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 18/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - URLSchemeAction

/// Represents a parsed `jackfield://` deep-link action.
///
/// Supported URLs:
/// - `jackfield://new-chat`               — open a new blank conversation
/// - `jackfield://search`                 — open the Search tab
/// - `jackfield://chat?text=Hello`        — open a new chat pre-filled with text
/// - `jackfield://chat?url=https://...`   — open a new chat pre-filled with a URL
/// - `jackfield://conversation?id=<UUID>` — open an existing conversation by ID
/// - `wtf.stump.jackfield:/oauth-callback?code=...&state=...` — complete an MCP OAuth authorization flow
///   (`jackfield://oauth-callback` is still accepted)
/// - `jackfield://a2a-oauth-callback?code=...&state=...` — complete an A2A agent OpenID Connect sign-in
enum URLSchemeAction: Equatable, Sendable {
    /// Open a new blank conversation.
    case newChat
    /// Open the Search tab.
    case search
    /// Open a new conversation with optional pre-filled text or URL.
    case chat(text: String?, url: String?)
    /// Open an existing conversation by its UUID.
    case conversation(id: UUID)
    /// Complete a pending MCP OAuth authorization flow with the callback URL.
    case oauthCallback(url: String)
    /// Complete a pending A2A agent OpenID Connect sign-in with the callback URL.
    case a2aOAuthCallback(url: String)
}
