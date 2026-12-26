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

// MARK: - AppAuthOIDCFlowOwner

nonisolated struct AppAuthOIDCFlowOwner: Equatable, Sendable {
    let credentialKey: String
    let generation: UUID
}

// MARK: - AppAuthOIDCManager

@MainActor
final class AppAuthOIDCManager {
    typealias FlowOwner = AppAuthOIDCFlowOwner

    let pendingFlows: LockedBox<[String: PendingFlow]>

    nonisolated struct PendingFlow {
        var session: (any OIDExternalUserAgentSession)?
        let continuation: CheckedContinuation<AppAuthOIDCTokenSet, Error>
        let owner: FlowOwner?
        let id: UUID

        init(
            session: (any OIDExternalUserAgentSession)? = nil,
            continuation: CheckedContinuation<AppAuthOIDCTokenSet, Error>,
            owner: FlowOwner? = nil,
            id: UUID = UUID()
        ) {
            self.session = session
            self.continuation = continuation
            self.owner = owner
            self.id = id
        }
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

    func authorize(
        _ request: AppAuthOIDCAuthorizationRequest,
        owner: FlowOwner? = nil
    ) async throws -> AppAuthOIDCTokenSet {
        let (authorizationRequest, flowState) = makeAuthorizationRequest(from: request)
        let flowID = UUID()
        let flows = pendingFlows
        let cancellationFlow = LockedBox<PendingFlow?>(nil)
        let cancellation = NSError(
            domain: OIDGeneralErrorDomain,
            code: OIDErrorCode.userCanceledAuthorizationFlow.rawValue
        )
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                flows.withValue { dictionary in
                    dictionary[flowState] = PendingFlow(
                        session: nil,
                        continuation: continuation,
                        owner: owner,
                        id: flowID
                    )
                }
                guard !Task.isCancelled else {
                    if let flow = AppAuthOIDCManager.claimFlow(
                        flows: flows,
                        flowState: flowState,
                        flowID: flowID
                    ) {
                        AppAuthOIDCManager.resume(flow, result: .failure(CancellationError()))
                    }
                    return
                }
                let callback = makeAuthorizationCallback(flowState: flowState, flowID: flowID)
                do {
                    let session = try presentationProvider.presentAuthorizationRequest(
                        authorizationRequest, callback: callback
                    )
                    let attached = flows.withValue { dictionary -> Bool in
                        guard var flow = dictionary[flowState], flow.id == flowID else { return false }
                        flow.session = session
                        dictionary[flowState] = flow
                        return true
                    }
                    if !attached {
                        let failureScheduled = cancellationFlow.withValue { $0 != nil }
                        if !failureScheduled {
                            session.failExternalUserAgentFlowWithError(cancellation)
                        }
                    }
                } catch {
                let failure = AppAuthOIDCManager.isCancellationError(error) ? CancellationError() : error
                AppAuthOIDCManager.finishIfNeeded(
                    flows: flows,
                    flowState: flowState,
                    flowID: flowID,
                    result: .failure(failure)
                )
                }
            }
        } onCancel: {
            guard let flow = AppAuthOIDCManager.claimFlow(
                flows: flows,
                flowState: flowState,
                flowID: flowID
            ) else { return }
            if flow.session != nil {
                cancellationFlow.withValue { $0 = flow }
                Task { @MainActor in
                    let session = cancellationFlow.withValue { $0?.session }
                    session?.failExternalUserAgentFlowWithError(cancellation)
                }
            }
            flow.continuation.resume(throwing: CancellationError())
        }
    }

    func authorize(
        _ request: AppAuthOIDCAuthorizationRequest,
        credentialKey: String,
        generation: UUID
    ) async throws -> AppAuthOIDCTokenSet {
        try await authorize(
            request,
            owner: FlowOwner(credentialKey: credentialKey, generation: generation)
        )
    }

    func handleCallbackURL(_ url: URL) -> Bool {
        guard url.scheme?.caseInsensitiveCompare(redirectURL.scheme ?? "") == .orderedSame,
              url.host?.caseInsensitiveCompare(redirectURL.host ?? "") == .orderedSame,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let state = components.queryItems?.first(where: { $0.name == "state" })?.value,
              let flow = pendingFlows.withValue({ $0[state] }),
              let session = flow.session else { return false }
        do {
            try session.resumeExternalUserAgentFlow(url)
        } catch {
            guard let claimedFlow = AppAuthOIDCManager.claimFlow(
                flows: pendingFlows,
                flowState: state,
                flowID: flow.id
            ) else { return true }
            session.failExternalUserAgentFlowWithError(error)
            let failure: Error
            if AppAuthOIDCManager.isCancellationError(error) {
                failure = CancellationError()
            } else {
                failure = errorMapper.authorizationError(from: error)
            }
            AppAuthOIDCManager.resume(claimedFlow, result: .failure(failure))
        }
        return true
    }

    func cancelPendingFlows(
        failingWith code: OIDErrorCode = .userCanceledAuthorizationFlow,
        owner: FlowOwner? = nil
    ) {
        let flows = pendingFlows.withValue { dictionary -> [String: PendingFlow] in
            guard let owner else {
                let allFlows = dictionary
                dictionary.removeAll()
                return allFlows
            }
            let states = dictionary.filter { $0.value.owner == owner }.map { $0.key }
            var claimed: [String: PendingFlow] = [:]
            for state in states {
                if let flow = dictionary.removeValue(forKey: state) {
                    claimed[state] = flow
                }
            }
            return claimed
        }
        let cancellation = NSError(domain: OIDGeneralErrorDomain, code: code.rawValue)
        for flow in flows.values {
            flow.session?.failExternalUserAgentFlowWithError(cancellation)
            flow.continuation.resume(throwing: CancellationError())
        }
    }

    func cancelPendingFlows(
        failingWith code: OIDErrorCode = .userCanceledAuthorizationFlow,
        credentialKey: String,
        generation: UUID
    ) {
        cancelPendingFlows(
            failingWith: code,
            owner: FlowOwner(credentialKey: credentialKey, generation: generation)
        )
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
        let continuationBox = LockedBox<CheckedContinuation<AppAuthOIDCTokenSet, Error>?>(nil)
        let errorMapper = self.errorMapper

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                _ = continuationBox.swap(with: continuation)
                guard !Task.isCancelled else {
                    continuationBox.swap(with: nil)?.resume(throwing: CancellationError())
                    return
                }
                OIDAuthorizationService.perform(tokenRequest) { response, error in
                    if let response, let accessToken = response.accessToken {
                        guard let continuation = continuationBox.swap(with: nil) else { return }
                        continuation.resume(returning: AppAuthOIDCTokenSet(
                            accessToken: accessToken,
                            refreshToken: response.refreshToken,
                            expirationDate: response.accessTokenExpirationDate,
                            idToken: response.idToken
                        ))
                    } else {
                        Task { @MainActor in
                            guard let continuation = continuationBox.swap(with: nil) else { return }
                            if AppAuthOIDCManager.isCancellationError(error) {
                                continuation.resume(throwing: CancellationError())
                            } else {
                                continuation.resume(throwing: errorMapper.refreshError(from: error))
                            }
                        }
                    }
                }
            }
        } onCancel: {
            continuationBox.swap(with: nil)?.resume(throwing: CancellationError())
        }
    }

    nonisolated static func revoke(
        endpoint: URL,
        clientID: String,
        refreshToken: String,
        session: URLSession = .shared
    ) async {
        _ = await revokeChecked(
            endpoint: endpoint,
            clientID: clientID,
            token: refreshToken,
            tokenTypeHint: "refresh_token",
            session: session
        )
    }

    private func makeAuthorizationRequest(
        from request: AppAuthOIDCAuthorizationRequest
    ) -> (authorizationRequest: OIDAuthorizationRequest, flowState: String) {
        let baseAuthorizationRequest = OIDAuthorizationRequest(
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
        let flowState = baseAuthorizationRequest.state ?? UUID().uuidString
        let authorizationRequest: OIDAuthorizationRequest
        if baseAuthorizationRequest.state == nil {
            authorizationRequest = OIDAuthorizationRequest(
                configuration: baseAuthorizationRequest.configuration,
                clientId: baseAuthorizationRequest.clientID,
                clientSecret: baseAuthorizationRequest.clientSecret,
                scope: baseAuthorizationRequest.scope,
                redirectURL: baseAuthorizationRequest.redirectURL,
                responseType: baseAuthorizationRequest.responseType,
                state: flowState,
                nonce: baseAuthorizationRequest.nonce,
                codeVerifier: baseAuthorizationRequest.codeVerifier,
                codeChallenge: baseAuthorizationRequest.codeChallenge,
                codeChallengeMethod: baseAuthorizationRequest.codeChallengeMethod,
                additionalParameters: baseAuthorizationRequest.additionalParameters
            )
        } else {
            authorizationRequest = baseAuthorizationRequest
        }
        return (authorizationRequest, flowState)
    }

    private func makeAuthorizationCallback(
        flowState: String,
        flowID: UUID
    ) -> OIDAuthStateAuthorizationCallback {
        let flows = pendingFlows
        let errorMapper = self.errorMapper
        return { authState, error in
            Task { @MainActor in
                if let authState, let tokens = AppAuthOIDCManager.tokenSet(from: authState) {
                    AppAuthOIDCManager.finishIfNeeded(
                        flows: flows,
                        flowState: flowState,
                        flowID: flowID,
                        result: .success(tokens)
                    )
                } else {
                    guard let flow = AppAuthOIDCManager.claimFlow(
                        flows: flows,
                        flowState: flowState,
                        flowID: flowID
                    ) else { return }
                    let failure: Error
                    if AppAuthOIDCManager.isCancellationError(error) {
                        failure = CancellationError()
                    } else {
                        failure = errorMapper.authorizationError(from: error)
                    }
                    AppAuthOIDCManager.resume(flow, result: .failure(failure))
                }
            }
        }
    }

    private nonisolated static func claimFlow(
        flows: LockedBox<[String: PendingFlow]>,
        flowState: String,
        flowID: UUID
    ) -> PendingFlow? {
        flows.withValue { dictionary in
            guard let flow = dictionary[flowState], flow.id == flowID else { return nil }
            dictionary.removeValue(forKey: flowState)
            return flow
        }
    }

    private nonisolated static func finishIfNeeded(
        flows: LockedBox<[String: PendingFlow]>,
        flowState: String,
        flowID: UUID,
        result: Result<AppAuthOIDCTokenSet, Error>
    ) {
        guard let flow = claimFlow(flows: flows, flowState: flowState, flowID: flowID) else { return }
        resume(flow, result: result)
    }

    private nonisolated static func resume(
        _ flow: PendingFlow,
        result: Result<AppAuthOIDCTokenSet, Error>
    ) {
        switch result {
        case .success(let tokens):
            flow.continuation.resume(returning: tokens)
        case .failure(let error):
            flow.continuation.resume(throwing: error)
        }
    }

    private nonisolated static func isCancellationError(_ error: Error?) -> Bool {
        guard let error else { return false }
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        return nsError.domain == OIDGeneralErrorDomain &&
            nsError.code == OIDErrorCode.userCanceledAuthorizationFlow.rawValue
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

extension AppAuthOIDCManager {
    /// Revokes a token and reports whether the server accepted the revocation. Only a successful
    /// HTTP response is success; callers can therefore retain local credentials for a retry.
    @discardableResult
    nonisolated static func revokeChecked(
        endpoint: URL,
        clientID: String,
        token: String,
        tokenTypeHint: String = "refresh_token",
        session: URLSession = .shared
    ) async -> Bool {
        guard !token.isEmpty, tokenTypeHint == "refresh_token" || tokenTypeHint == "access_token" else {
            return false
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [
            .init(name: "token", value: token),
            .init(name: "token_type_hint", value: tokenTypeHint),
            .init(name: "client_id", value: clientID)
        ]
        // Form decoding treats `+` as a space; percent-encoding leaves every other `+` literal.
        let encodedBody = body.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        request.httpBody = encodedBody?.data(using: .utf8)
        do {
            let (_, response) = try await session.data(for: request, delegate: ServerRequestRedirectDelegate.shared)
            guard let httpResponse = response as? HTTPURLResponse else { return false }
            return (200..<300).contains(httpResponse.statusCode)
        } catch {
            return false
        }
    }

    /// Explicit access-token fallback for credentials that do not have a refresh token.
    @discardableResult
    nonisolated static func revokeAccessTokenChecked(
        endpoint: URL,
        clientID: String,
        accessToken: String,
        session: URLSession = .shared
    ) async -> Bool {
        await revokeChecked(
            endpoint: endpoint,
            clientID: clientID,
            token: accessToken,
            tokenTypeHint: "access_token",
            session: session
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
