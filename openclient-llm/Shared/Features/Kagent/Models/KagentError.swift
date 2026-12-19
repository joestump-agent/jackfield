//
//  KagentError.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf

/// The error every kagent request fails with, mapped from Connect status codes before anything
/// reaches a ViewModel. User-facing messages are generic: a server payload is never shown.
nonisolated enum KagentError: Error, LocalizedError, Sendable, Equatable {
    /// The server rejected the token, including after the single refresh and retry.
    case unauthenticated
    case permissionDenied
    case notFound
    case failedPrecondition
    /// A streamed send the server refused to take, which it may take when asked again. `retryAfter`
    /// is the pause the refusal asked for, in seconds; nothing means a session that is not ready
    /// for a new turn yet. Only the streamed send reads this from the refusal's details: the same
    /// status elsewhere means the resource itself, `CancelTask`'s ended run among them.
    case sendNotAccepted(retryAfter: TimeInterval?)
    case unavailable
    case deadlineExceeded
    /// The caller's task was cancelled. Cancellation is control flow, not a user-facing failure.
    case cancelled
    /// The server's answer could not be read as the message the RPC declares.
    case invalidResponse
    /// A status code that has no user-facing meaning of its own.
    case unknown(code: Connect.Code)
    case invalidConfiguration(KagentError.ConfigurationProblem)

    nonisolated enum ConfigurationProblem: Equatable, Sendable {
        case missingServerURL
        case invalidServerURL
        /// No request was sent because there is no valid access token.
        case signedOut
    }

    // MARK: - LocalizedError

    var errorDescription: String? {
        switch self {
        case .unauthenticated:
            String(localized: "Your kagent sign-in is no longer valid. Sign in again from Settings > Agents.")
        case .permissionDenied:
            String(localized: "The kagent server did not allow this request.")
        case .notFound:
            String(localized: "The kagent server could not find this item.")
        case .failedPrecondition:
            String(localized: "The kagent server cannot complete this request yet. Try again shortly.")
        case .sendNotAccepted(retryAfter: nil):
            String(localized: "The kagent session was not ready to take this message, so it was not sent.")
        case .sendNotAccepted:
            String(localized: "The kagent server was still busy with your previous message, so it was not sent.")
        case .unavailable:
            String(localized: "The kagent server is temporarily unavailable. Try again.")
        case .deadlineExceeded:
            String(localized: "The kagent server took too long to respond.")
        case .cancelled:
            String(localized: "The request was cancelled.")
        case .invalidResponse:
            String(localized: "The kagent server returned a response that could not be read.")
        case .unknown:
            String(localized: "The kagent request failed.")
        case .invalidConfiguration(.missingServerURL):
            String(localized: "Enter the kagent server URL in Settings > Agents.")
        case .invalidConfiguration(.invalidServerURL):
            String(localized: "The kagent server URL is not valid.")
        case .invalidConfiguration(.signedOut):
            String(localized: "Sign in to the kagent server from Settings > Agents.")
        }
    }

    /// Whether repeating the same request can succeed without the user changing anything.
    var isRetryable: Bool {
        switch self {
        case .unavailable, .deadlineExceeded, .sendNotAccepted:
            true
        default:
            false
        }
    }

    // MARK: - Mapping

    /// - parameter responseCode: The status of the answer. A unary interceptor refusal is not
    ///   an HTTP answer: Connect reports it with `.ok`. A refused stream reports the refusal's
    ///   own code and its cause as the exception, as a server rejection does without one.
    init(connectError: ConnectError, responseCode: Connect.Code) {
        if let authError = connectError.exception as? KagentAuthError {
            self = Self.refused(authError)
        } else if responseCode == .canceled {
            self = .cancelled
        } else if responseCode == .ok {
            if connectError.code == .unauthenticated {
                self = .invalidConfiguration(.signedOut)
            } else if connectError.code == .unavailable {
                self = .unavailable
            } else {
                self = .invalidResponse
            }
        } else {
            self = Self.typedByStatus[connectError.code] ?? .unknown(code: connectError.code)
        }
    }

    /// The status codes that mean something to the user; every other one stays `unknown`.
    private static let typedByStatus: [Connect.Code: KagentError] = [
        .unauthenticated: .unauthenticated,
        .permissionDenied: .permissionDenied,
        .notFound: .notFound,
        .failedPrecondition: .failedPrecondition,
        .unavailable: .unavailable,
        .deadlineExceeded: .deadlineExceeded
    ]

    /// A refusal by the sign-in layer means signed out only when the session is gone; a token that could not be
    /// obtained for any other reason, such as an offline refresh, is transient.
    private static func refused(_ error: KagentAuthError) -> KagentError {
        error == .signInRequired ? .invalidConfiguration(.signedOut) : .unavailable
    }

    /// The error for a stream that ended with a failure status, or `nil` when it ended cleanly.
    /// A failed precondition is read from the a2a details first, because that is how a refused
    /// send arrives; every other answer, and a precondition that names no refusal, maps by status.
    init?(streamCode: Connect.Code, error: (any Error)?) {
        guard streamCode != .ok else { return nil }
        let connectError = (error as? ConnectError) ?? ConnectError(code: streamCode, message: nil)
        if streamCode == .failedPrecondition, let refusal = Self.sendRefusal(in: connectError) {
            self = refusal
        } else {
            self.init(connectError: connectError, responseCode: streamCode)
        }
    }

    /// The refusal of a streamed send, read out of the error's details, or `nil` when they name
    /// none. a2a-go sends both refusals as a failed precondition carrying an `ErrorInfo` of the
    /// a2a domain and the unsupported-operation reason; kagent names a busy session's refusal again
    /// in the detail's metadata, with the pause to wait before asking once more. The details belong
    /// to the server: nothing read here is logged or shown.
    private static func sendRefusal(in connectError: ConnectError) -> KagentError? {
        guard let detail = connectError.details.first(where: { $0.type == KagentErrorInfo.protoMessageName }),
              let payload = detail.payload,
              let info = try? KagentErrorInfo(serializedBytes: payload),
              info.domain == KagentErrorInfo.a2aProtocolDomain,
              info.reason == KagentErrorInfo.unsupportedOperationReason
        else { return nil }
        guard info.metadata[KagentErrorInfo.reasonKey] == KagentErrorInfo.sendNotAcceptedReason else {
            return .sendNotAccepted(retryAfter: nil)
        }
        let retryAfter = info.metadata[KagentErrorInfo.retryAfterKey]
            .flatMap { Double($0) }
            .flatMap { $0 > 0 ? $0 / 1000 : nil }
        return .sendNotAccepted(retryAfter: retryAfter)
    }
}
