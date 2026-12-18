//
//  KagentCredentials.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - KagentCredentials

/// The kagent session stored in the Keychain. `origin` binds the tokens to the server they were
/// issued for, so they are never sent to a different scheme, host, or port.
nonisolated struct KagentCredentials: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var accessTokenExpirationDate: Date?
    var origin: String
    var principalID: String?
    var principalLabel: String?
}

// MARK: - KagentOAuthMetadata

/// Non-sensitive kagent sign-in configuration: the server to call, the OpenID Connect issuer to
/// sign in with, and the public OAuth client ID registered with that issuer.
nonisolated struct KagentServerConfiguration: Codable, Equatable, Sendable {
    var serverURL: String
    var issuerURL: String
    var clientID: String

    static let empty = KagentServerConfiguration(serverURL: "", issuerURL: "", clientID: "")
}

/// Non-sensitive OpenID Connect endpoints resolved for the configured issuer. Tokens never appear
/// here; they live in `KagentCredentials` in the Keychain.
nonisolated struct KagentOAuthMetadata: Codable, Equatable, Sendable {
    var issuer: String
    var authorizationEndpoint: String
    var tokenEndpoint: String
    var revocationEndpoint: String?
}
