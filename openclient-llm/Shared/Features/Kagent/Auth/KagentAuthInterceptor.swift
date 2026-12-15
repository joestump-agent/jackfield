//
//  KagentAuthInterceptor.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

/// Adds `authorization: Bearer <token>` call metadata to kagent calls for `allowedOrigin`. A unary
/// call the server answers as unauthenticated is refreshed once and sent again; the second answer is
/// final.
///
/// A request for any other origin is refused without a token, and the token provider is asked for
/// a token for `allowedOrigin` by name, so the bearer token is never sent to a server it was not
/// issued for: neither by a client built with the wrong base URL, nor by one built for a server the
/// user has since replaced in Settings.
///
/// Connect 1.2.3 has no retry facility. The retry relies on three of its documented behaviours,
/// which `KagentAuthInterceptorTests` pin against the real `ProtocolClient`: Connect creates one
/// interceptor per call, so the retry state belongs to a single request; the `proceed` closure of
/// `handleUnaryRequest` can be invoked again to send the same request with new headers, and the
/// answer then passes through `handleUnaryRawResponse` once more; and the gRPC-Web protocol
/// interceptor runs before this one on the response path, so `response.code` is already the final
/// Connect code. A refused call completes with `code == .ok` and the `ConnectError` in
/// `ResponseMessage.result`.
nonisolated final class KagentAuthInterceptor: UnaryInterceptor, StreamInterceptor {
    // MARK: - Properties

    private let tokenProvider: any KagentAccessTokenProvider
    /// The `scheme://host[:port]` the token was issued for; see `KagentServerAddress.origin(of:)`.
    private let allowedOrigin: String
    private let state = KagentAuthInterceptorState()

    // MARK: - Init

    init(tokenProvider: any KagentAccessTokenProvider, allowedOrigin: String) {
        self.tokenProvider = tokenProvider
        self.allowedOrigin = allowedOrigin
    }

    static func factory(
        tokenProvider: any KagentAccessTokenProvider,
        allowedOrigin: String
    ) -> InterceptorFactory {
        InterceptorFactory { _ in
            KagentAuthInterceptor(tokenProvider: tokenProvider, allowedOrigin: allowedOrigin)
        }
    }

    // MARK: - Unary

    func handleUnaryRequest<Message: ProtobufMessage>(
        _ request: HTTPRequest<Message>,
        proceed: @escaping @Sendable (Result<HTTPRequest<Message>, ConnectError>) -> Void
    ) {
        state.setResend { headers in
            proceed(.success(HTTPRequest(
                url: request.url,
                headers: headers,
                message: request.message,
                method: request.method,
                trailers: request.trailers,
                idempotencyLevel: request.idempotencyLevel
            )))
        }
        state.setHeaders(request.headers)
        guard Self.isAllowed(request.url, origin: allowedOrigin) else {
            proceed(.failure(Self.refused(KagentAuthError.signInRequired)))
            return
        }
        Task { @MainActor in
            do {
                let token = try await tokenProvider.validAccessToken(for: allowedOrigin)
                state.setToken(token)
                proceed(.success(request.withAuthorization(token)))
            } catch {
                proceed(.failure(Self.refused(error)))
            }
        }
    }

    func handleUnaryRawResponse(
        _ response: HTTPResponse,
        proceed: @escaping @Sendable (HTTPResponse) -> Void
    ) {
        guard response.code == .unauthenticated, let attempt = state.claimRetry() else {
            proceed(response)
            return
        }
        Task { @MainActor in
            do {
                let token = try await tokenProvider.accessToken(replacing: attempt.token, for: allowedOrigin)
                attempt.resend(attempt.headers.withAuthorization(token))
            } catch {
                proceed(response)
            }
        }
    }

    // MARK: - Stream

    /// Streams carry the token but are not retried: a rejected stream ends and the caller starts a
    /// new one with a refreshed token.
    func handleStreamStart(
        _ request: HTTPRequest<Void>,
        proceed: @escaping @Sendable (Result<HTTPRequest<Void>, ConnectError>) -> Void
    ) {
        guard Self.isAllowed(request.url, origin: allowedOrigin) else {
            proceed(.failure(Self.refused(KagentAuthError.signInRequired)))
            return
        }
        Task { @MainActor in
            do {
                let token = try await tokenProvider.validAccessToken(for: allowedOrigin)
                proceed(.success(HTTPRequest(
                    url: request.url,
                    headers: request.headers.withAuthorization(token),
                    message: request.message,
                    method: request.method,
                    trailers: request.trailers,
                    idempotencyLevel: request.idempotencyLevel
                )))
            } catch {
                proceed(.failure(Self.refused(error)))
            }
        }
    }

    // MARK: - Private

    private static func isAllowed(_ url: URL, origin: String) -> Bool {
        KagentServerAddress.origin(of: url) == origin
    }

    /// The failure Connect completes a refused call with: `code == .ok` and this error in `result`.
    /// The message is fixed; the underlying error carries no token. Only a signed-out caller is
    /// unauthenticated; any other failure, such as an offline refresh, leaves the session in place,
    /// so it is reported as transient rather than as a reason to sign in again.
    private static func refused(_ error: Error) -> ConnectError {
        let isSignedOut = (error as? KagentAuthError) == .signInRequired
        return ConnectError(
            code: isSignedOut ? .unauthenticated : .unavailable,
            message: isSignedOut ? "kagent sign-in required" : "kagent access token unavailable",
            exception: error
        )
    }
}

// MARK: - KagentAuthInterceptorState

// The request details a retry needs. Connect invokes interceptor callbacks from several queues.
// Safety: `resend`, `headers`, `token`, and `hasRetried` are only read or written while holding `lock`.
private nonisolated final class KagentAuthInterceptorState: @unchecked Sendable {
    struct RetryAttempt {
        let token: String
        let headers: Headers
        fileprivate let resend: @Sendable (Headers) -> Void
    }

    private let lock = NSLock()
    private var resend: (@Sendable (Headers) -> Void)?
    private var headers: Headers = [:]
    private var token: String?
    private var hasRetried = false

    func setResend(_ resend: @escaping @Sendable (Headers) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        self.resend = resend
    }

    func setHeaders(_ headers: Headers) {
        lock.lock()
        defer { lock.unlock() }
        self.headers = headers
    }

    func setToken(_ token: String) {
        lock.lock()
        defer { lock.unlock() }
        self.token = token
    }

    /// Claims the single retry, or returns `nil` when this call already retried or was sent
    /// without a token.
    func claimRetry() -> RetryAttempt? {
        lock.lock()
        defer { lock.unlock() }
        guard !hasRetried, let token, let resend else { return nil }
        hasRetried = true
        return RetryAttempt(token: token, headers: headers, resend: resend)
    }
}

private extension Headers {
    func withAuthorization(_ token: String) -> Headers {
        var headers = self
        headers["authorization"] = ["Bearer \(token)"]
        return headers
    }
}

private extension HTTPRequest {
    func withAuthorization(_ token: String) -> HTTPRequest {
        HTTPRequest(
            url: url,
            headers: headers.withAuthorization(token),
            message: message,
            method: method,
            trailers: trailers,
            idempotencyLevel: idempotencyLevel
        )
    }
}
