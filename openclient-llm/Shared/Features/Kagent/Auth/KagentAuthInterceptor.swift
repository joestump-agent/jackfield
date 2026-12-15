//
//  KagentAuthInterceptor.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

/// Adds `authorization: Bearer <token>` call metadata to every kagent call. A unary call the server
/// answers as unauthenticated is refreshed once and sent again; the second answer is final.
///
/// Connect creates one interceptor per call, so the retry state belongs to a single request.
nonisolated final class KagentAuthInterceptor: UnaryInterceptor, StreamInterceptor {
    // MARK: - Properties

    private let tokenProvider: any KagentAccessTokenProvider
    private let state = KagentAuthInterceptorState()

    // MARK: - Init

    init(tokenProvider: any KagentAccessTokenProvider) {
        self.tokenProvider = tokenProvider
    }

    static func factory(tokenProvider: any KagentAccessTokenProvider) -> InterceptorFactory {
        InterceptorFactory { _ in KagentAuthInterceptor(tokenProvider: tokenProvider) }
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
        Task { @MainActor in
            do {
                let token = try await tokenProvider.validAccessToken()
                state.setToken(token)
                proceed(.success(request.withAuthorization(token)))
            } catch {
                proceed(.failure(ConnectError(
                    code: .unauthenticated,
                    message: "kagent sign-in required",
                    exception: error
                )))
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
                let token = try await tokenProvider.accessToken(replacing: attempt.token)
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
        Task { @MainActor in
            do {
                let token = try await tokenProvider.validAccessToken()
                proceed(.success(HTTPRequest(
                    url: request.url,
                    headers: request.headers.withAuthorization(token),
                    message: request.message,
                    method: request.method,
                    trailers: request.trailers,
                    idempotencyLevel: request.idempotencyLevel
                )))
            } catch {
                proceed(.failure(ConnectError(
                    code: .unauthenticated,
                    message: "kagent sign-in required",
                    exception: error
                )))
            }
        }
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
