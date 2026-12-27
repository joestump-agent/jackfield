//
//  URLSchemeManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 18/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - URLSchemeManager

/// Holds the pending deep-link action until `HomeViewModel` can process it.
@Observable
@MainActor
final class URLSchemeManager {
    // MARK: - Singleton

    static let shared = URLSchemeManager()

    // MARK: - Properties

    var pendingAction: URLSchemeAction?
    var pendingResolvedConversation: Conversation?

    /// Hands an A2A agent OpenID Connect callback to the manager that started the sign-in. The
    /// sign-in it completes exists only in this process's memory, so the callback is handed over at
    /// once instead of waiting for a view that could replace it or be absent.
    @ObservationIgnored
    private let a2aCallbackHandler: @MainActor (URL) -> Void

    // MARK: - Init

    init(
        a2aCallbackHandler: @escaping @MainActor (URL) -> Void = { url in
            A2AAgentStore.shared.handleOAuthCallback(url)
        }
    ) {
        self.a2aCallbackHandler = a2aCallbackHandler
    }

    // MARK: - Public

    /// Takes a URL the app received through its URL scheme.
    ///
    func receive(_ url: URL) {
        guard let action = URLSchemeParser.parse(url) else { return }
        switch action {
        case .a2aOAuthCallback(let urlString):
            guard let callbackURL = URL(string: urlString) else { return }
            a2aCallbackHandler(callbackURL)
        default:
            pendingAction = action
        }
    }
}
