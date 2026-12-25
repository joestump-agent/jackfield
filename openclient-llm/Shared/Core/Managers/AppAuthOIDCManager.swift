//
//  AppAuthOIDCManager.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import Foundation

// MARK: - AppAuthOIDCAuthorizationRequest

nonisolated struct AppAuthOIDCAuthorizationRequest: Sendable {
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let issuer: URL
    let clientID: String
    let redirectURL: URL
    let scopes: [String]
}

// MARK: - AppAuthOIDCTokenSet

nonisolated struct AppAuthOIDCTokenSet: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let expirationDate: Date?
    var idToken: String?
}

// MARK: - AppAuthOIDCErrorMapper

nonisolated protocol AppAuthOIDCErrorMapper: Sendable {
    @MainActor
    func authorizationError(from error: Error?) -> Error
    @MainActor
    func refreshError(from error: Error?) -> Error
}

// MARK: - AppAuthOIDCPresentationProviding

@MainActor
protocol AppAuthOIDCPresentationProviding: Sendable {
    func presentAuthorizationRequest(
        _ request: OIDAuthorizationRequest,
        callback: @escaping OIDAuthStateAuthorizationCallback
    ) throws -> any OIDExternalUserAgentSession
}

// MARK: - AppAuthOIDCManager

@MainActor
final class AppAuthOIDCManager {
    let pendingFlows: LockedBox<[String: PendingFlow]>

    struct PendingFlow {
        let session: any OIDExternalUserAgentSession
        let continuation: CheckedContinuation<AppAuthOIDCTokenSet, Error>
    }

    private let redirectURL: URL
    private let errorMapper: any AppAuthOIDCErrorMapper
    private let presentationProvider: any AppAuthOIDCPresentationProviding

    init(
        redirectURL: URL,
        errorMapper: any AppAuthOIDCErrorMapper,
        presentationProvider: any AppAuthOIDCPresentationProviding,
        pendingFlows: LockedBox<[String: PendingFlow]> = LockedBox([:])
    ) {
        self.redirectURL = redirectURL
        self.errorMapper = errorMapper
        self.presentationProvider = presentationProvider
        self.pendingFlows = pendingFlows
    }

    func authorize(_ request: AppAuthOIDCAuthorizationRequest) async throws -> AppAuthOIDCTokenSet {
        let authorizationRequest = OIDAuthorizationRequest(
            configuration: OIDServiceConfiguration(
                authorizationEndpoint: request.authorizationEndpoint,
                tokenEndpoint: request.tokenEndpoint,
                issuer: request.issuer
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
            let callback = makeAuthorizationCallback(flowState: flowState)
            do {
                let session = try presentationProvider.presentAuthorizationRequest(
                    authorizationRequest, callback: callback
                )
                pendingFlows.withValue { $0[flowState] = PendingFlow(session: session, continuation: continuation) }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    func handleCallbackURL(_ url: URL) -> Bool {
        guard url.scheme?.caseInsensitiveCompare(redirectURL.scheme ?? "") == .orderedSame,
              url.host?.caseInsensitiveCompare(redirectURL.host ?? "") == .orderedSame,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let state = components.queryItems?.first(where: { $0.name == "state" })?.value,
              let flow = pendingFlows.withValue({ $0[state] }) else { return false }
        do {
            try flow.session.resumeExternalUserAgentFlow(url)
        } catch {
            flow.session.failExternalUserAgentFlowWithError(error)
            finishIfNeeded(flowState: state, result: .failure(errorMapper.authorizationError(from: error)))
        }
        return true
    }

    func cancelPendingFlows(failingWith code: OIDErrorCode = .userCanceledAuthorizationFlow) {
        let flows = pendingFlows.swap(with: [:])
        let cancellation = NSError(domain: OIDGeneralErrorDomain, code: code.rawValue)
        for flow in flows.values {
            flow.session.failExternalUserAgentFlowWithError(cancellation)
            flow.continuation.resume(throwing: errorMapper.authorizationError(from: cancellation))
        }
    }

    nonisolated func refresh(
        authorizationEndpoint: URL,
        tokenEndpoint: URL,
        issuer: URL,
        clientID: String,
        refreshToken: String
    ) async throws -> AppAuthOIDCTokenSet {
        let tokenRequest = OIDTokenRequest(
            configuration: OIDServiceConfiguration(
                authorizationEndpoint: authorizationEndpoint,
                tokenEndpoint: tokenEndpoint,
                issuer: issuer
            ),
            grantType: OIDGrantTypeRefreshToken,
            authorizationCode: nil,
            redirectURL: nil,
            clientID: clientID,
            clientSecret: nil,
            scopes: nil,
            refreshToken: refreshToken,
            codeVerifier: nil,
            additionalParameters: nil
        )
        return try await withCheckedThrowingContinuation { continuation in
            OIDAuthorizationService.perform(tokenRequest) { response, error in
                if let response, let accessToken = response.accessToken {
                    continuation.resume(returning: AppAuthOIDCTokenSet(
                        accessToken: accessToken,
                        refreshToken: response.refreshToken,
                        expirationDate: response.accessTokenExpirationDate,
                        idToken: response.idToken
                    ))
                } else {
                    Task { @MainActor in
                        continuation.resume(throwing: self.errorMapper.refreshError(from: error))
                    }
                }
            }
        }
    }

    nonisolated static func revoke(
        endpoint: URL,
        clientID: String,
        refreshToken: String,
        session: URLSession = .shared
    ) async {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [
            .init(name: "token", value: refreshToken),
            .init(name: "token_type_hint", value: "refresh_token"),
            .init(name: "client_id", value: clientID)
        ]
        // The body is read as form-encoded, where `+` means a space, so a token holding `+`
        // carries it as %2B. Percent-encoding leaves every other `+` a literal one, so
        // replacing them all is safe.
        let encodedBody = body.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        request.httpBody = encodedBody?.data(using: .utf8)
        _ = try? await session.data(for: request, delegate: ServerRequestRedirectDelegate.shared)
    }

    private func makeAuthorizationCallback(flowState: String) -> OIDAuthStateAuthorizationCallback {
        { authState, error in
            Task { @MainActor in
                if let authState, let tokens = Self.tokenSet(from: authState) {
                    self.finishIfNeeded(flowState: flowState, result: .success(tokens))
                } else {
                    self.finishIfNeeded(
                        flowState: flowState,
                        result: .failure(self.errorMapper.authorizationError(from: error))
                    )
                }
            }
        }
    }

    private func finishIfNeeded(flowState: String, result: Result<AppAuthOIDCTokenSet, Error>) {
        guard let flow = pendingFlows.withValue({ $0.removeValue(forKey: flowState) }) else { return }
        switch result {
        case .success(let tokens):
            flow.continuation.resume(returning: tokens)
        case .failure(let error):
            flow.continuation.resume(throwing: error)
        }
    }

    private nonisolated static func tokenSet(from authState: OIDAuthState) -> AppAuthOIDCTokenSet? {
        guard let response = authState.lastTokenResponse,
              let accessToken = response.accessToken, !accessToken.isEmpty else { return nil }
        return AppAuthOIDCTokenSet(
            accessToken: accessToken,
            refreshToken: response.refreshToken,
            expirationDate: response.accessTokenExpirationDate,
            idToken: response.idToken
        )
    }
}

// MARK: - DefaultAppAuthOIDCPresentationProvider

@MainActor
struct DefaultAppAuthOIDCPresentationProvider: AppAuthOIDCPresentationProviding {
    func presentAuthorizationRequest(
        _ request: OIDAuthorizationRequest,
        callback: @escaping OIDAuthStateAuthorizationCallback
    ) throws -> any OIDExternalUserAgentSession {
#if os(macOS)
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first else {
            throw A2AError.authenticationRequired
        }
        return OIDAuthState.authState(byPresenting: request, presenting: window, callback: callback)
#else
        guard let viewController = AppAuthPresentationAnchor.topViewController() else {
            throw A2AError.authenticationRequired
        }
        return OIDAuthState.authState(byPresenting: request, presenting: viewController, callback: callback)
#endif
    }
}

#if !os(macOS)
private enum AppAuthPresentationAnchor {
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

// MARK: - LockedBox

nonisolated final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }

    func swap(with newValue: Value) -> Value {
        withValue { current in
            let oldValue = current
            current = newValue
            return oldValue
        }
    }
}
