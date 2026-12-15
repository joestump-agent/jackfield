//
//  KagentAuthManager+AppAuth.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import AppAuth
import Foundation

// MARK: - KagentPendingAuthorizationFlows

/// Sign-in flows waiting for `jackfield://kagent-oauth-callback`. AppAuth keeps no flow state on
/// disk, so a sign-in interrupted by the app being terminated starts over on the next attempt.
enum KagentPendingAuthorizationFlows {
    struct Flow {
        let session: any OIDExternalUserAgentSession
        let continuation: CheckedContinuation<KagentTokenSet, Error>
    }

    static var current: [String: Flow] = [:]
}

// MARK: - KagentAuthManager

extension KagentAuthManager {
    /// AppAuth adds the PKCE verifier and challenge to the authorization request itself.
    static func presentAppAuthAuthorization(
        _ request: KagentAuthorizationRequest
    ) async throws -> KagentTokenSet {
        let authorizationRequest = OIDAuthorizationRequest(
            configuration: OIDServiceConfiguration(
                authorizationEndpoint: request.configuration.authorizationEndpoint,
                tokenEndpoint: request.configuration.tokenEndpoint,
                issuer: request.configuration.issuer
            ),
            clientId: request.clientID,
            clientSecret: nil,
            scopes: request.scopes,
            redirectURL: request.redirectURL,
            responseType: OIDResponseTypeCode,
            additionalParameters: nil
        )
        let flowState = authorizationRequest.state ?? UUID().uuidString
        return try await withCheckedThrowingContinuation { continuation in
#if os(macOS)
            guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first else {
                continuation.resume(throwing: KagentAuthError.presentationUnavailable)
                return
            }
            let session = OIDAuthState.authState(
                byPresenting: authorizationRequest,
                presenting: window,
                callback: makeAuthorizationCallback(flowState: flowState)
            )
#else
            guard let viewController = KagentAuthPresentationAnchor.topViewController() else {
                continuation.resume(throwing: KagentAuthError.presentationUnavailable)
                return
            }
            let session = OIDAuthState.authState(
                byPresenting: authorizationRequest,
                presenting: viewController,
                callback: makeAuthorizationCallback(flowState: flowState)
            )
#endif
            KagentPendingAuthorizationFlows.current[flowState] = .init(
                session: session,
                continuation: continuation
            )
        }
    }

    nonisolated static func performAppAuthRefresh(_ request: KagentRefreshRequest) async throws -> KagentTokenSet {
        let tokenRequest = OIDTokenRequest(
            configuration: OIDServiceConfiguration(
                authorizationEndpoint: request.configuration.authorizationEndpoint,
                tokenEndpoint: request.configuration.tokenEndpoint,
                issuer: request.configuration.issuer
            ),
            grantType: OIDGrantTypeRefreshToken,
            authorizationCode: nil,
            redirectURL: nil,
            clientID: request.clientID,
            clientSecret: nil,
            scopes: nil,
            refreshToken: request.refreshToken,
            codeVerifier: nil,
            additionalParameters: nil
        )
        return try await withCheckedThrowingContinuation { continuation in
            OIDAuthorizationService.perform(tokenRequest) { response, error in
                if let response, let accessToken = response.accessToken {
                    continuation.resume(returning: KagentTokenSet(
                        accessToken: accessToken,
                        refreshToken: response.refreshToken,
                        expirationDate: response.accessTokenExpirationDate
                    ))
                } else {
                    continuation.resume(throwing: rejectedGrantError(from: error))
                }
            }
        }
    }

    /// Only an explicit rejection by the provider is `signInRequired`; anything else, such as
    /// being offline, leaves the stored credentials alone.
    nonisolated static func rejectedGrantError(from error: Error?) -> Error {
        guard let error else { return KagentAuthError.signInFailed }
        let rejections: [OIDErrorCodeOAuthToken] = [.invalidGrant, .invalidClient, .unauthorizedClient]
        let nsError = error as NSError
        guard nsError.domain == OIDOAuthTokenErrorDomain,
              rejections.contains(where: { $0.rawValue == nsError.code }) else { return error }
        return KagentAuthError.signInRequired
    }

    nonisolated static func performAppAuthRevocation(
        _ endpoint: URL, _ clientID: String, _ refreshToken: String
    ) async {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue(
            "application/x-www-form-urlencoded",
            forHTTPHeaderField: "Content-Type"
        )
        var body = URLComponents()
        body.queryItems = [
            .init(name: "token", value: refreshToken),
            .init(name: "token_type_hint", value: "refresh_token"),
            .init(name: "client_id", value: clientID)
        ]
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)
        // Best effort: the local session is removed whether or not the provider accepts this.
        _ = try? await URLSession.shared.data(for: request, delegate: ServerRequestRedirectDelegate.shared)
    }

    private static func makeAuthorizationCallback(
        flowState: String
    ) -> OIDAuthStateAuthorizationCallback {
        { authState, error in
            Task { @MainActor in
                guard let flow = KagentPendingAuthorizationFlows.current.removeValue(forKey: flowState) else { return }
                if let authState, let tokens = KagentAuthManager.tokenSet(from: authState) {
                    flow.continuation.resume(returning: tokens)
                } else {
                    flow.continuation.resume(throwing: KagentAuthManager.signInError(from: error))
                }
            }
        }
    }

    private nonisolated static func tokenSet(from authState: OIDAuthState) -> KagentTokenSet? {
        guard let response = authState.lastTokenResponse,
              let accessToken = response.accessToken, !accessToken.isEmpty else { return nil }
        return KagentTokenSet(
            accessToken: accessToken,
            refreshToken: response.refreshToken,
            expirationDate: response.accessTokenExpirationDate
        )
    }

    private nonisolated static func signInError(from error: Error?) -> Error {
        guard let error else { return KagentAuthError.signInFailed }
        let nsError = error as NSError
        if nsError.domain == OIDGeneralErrorDomain,
           nsError.code == OIDErrorCode.userCanceledAuthorizationFlow.rawValue {
            return KagentAuthError.signInCancelled
        }
        return KagentAuthError.signInFailed
    }
}

#if !os(macOS)
private enum KagentAuthPresentationAnchor {
    static func topViewController() -> UIViewController? {
        let sceneWindows: [UIWindow] = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        guard let keyWindow = sceneWindows.first(where: { $0.isKeyWindow }) ?? sceneWindows.first,
              var top = keyWindow.rootViewController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        return top
    }
}
#endif
