//
//  A2AOIDCPrincipal.swift
//  openclient-llm
//
//  Created by Joe Stump on 26/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import Foundation

// MARK: - A2AOIDCPrincipal

/// Who an OpenID Connect sign-in is for, as the Agents page shows it: the first of the ID token's
/// `preferred_username`, `email`, `name` and `sub` claims that holds text. Only this label is kept
/// for an agent that is sent the access token, never the ID token itself.
nonisolated enum A2AOIDCPrincipal {
    static let claimOrder = ["preferred_username", "email", "name", "sub"]

    static func label(fromIDToken idToken: String?) -> String? {
        guard let idToken, let claims = OIDIDToken(idTokenString: idToken)?.claims else { return nil }
        for claim in claimOrder {
            if let value = (claims[claim] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }
        return nil
    }
}
