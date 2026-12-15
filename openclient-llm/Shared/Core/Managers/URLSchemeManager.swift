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

    @ObservationIgnored
    private let kagentCallbackHandler: @MainActor (URL) -> Void

    // MARK: - Init

    init(
        kagentCallbackHandler: @escaping @MainActor (URL) -> Void = {
            KagentAuthManager.shared.handleCallbackURL($0)
        }
    ) {
        self.kagentCallbackHandler = kagentCallbackHandler
    }

    // MARK: - Public

    /// Takes a URL the app received through its URL scheme.
    ///
    /// Most actions wait in `pendingAction` until `HomeViewModel` is on screen. The kagent sign-in
    /// callback is handed over at once instead: the sign-in it completes exists only in this
    /// process's memory, so a callback that waited for a view could be replaced by another pending
    /// action or arrive while no view is there to process it.
    func receive(_ url: URL) {
        guard let action = URLSchemeParser.parse(url) else { return }
        switch action {
        case .kagentOAuthCallback(let urlString):
            guard let callbackURL = URL(string: urlString) else { return }
            kagentCallbackHandler(callbackURL)
        default:
            pendingAction = action
        }
    }
}
