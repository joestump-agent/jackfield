//
//  A2AError.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The error every A2A request fails with, mapped from the JSON-RPC binding's error codes and
/// from the transport before anything reaches a ViewModel. It keeps no server text: the
/// specification's `error.message` and `error.data` are the server's and are never logged or
/// shown, so every message here is the app's own. Of `error.data` only the typed detail of a
/// refused send is read.
nonisolated enum A2AError: Error, LocalizedError, Sendable, Equatable {
    /// `-32001`: the task does not exist, expired, or is not the caller's to see.
    case taskNotFound
    /// `-32002`: the task already reached a terminal state.
    case taskNotCancelable
    /// `-32004`: the agent does not implement the operation, streaming and subscribing to a
    /// finished task among them. kagent also answers it, with nothing to tell it apart, to a
    /// message for a context whose previous task is still running.
    case unsupportedOperation
    /// `-32005`: a media type of a message part is not supported.
    case contentTypeNotSupported
    /// `-32602`: the request's parameters were refused.
    case invalidParameters
    /// The agent did not take the message because the session is still dispatching the previous
    /// input or held by a lifecycle operation, and says it may be asked again. The pause the
    /// server asked for on the refusal, when it named one.
    case sendNotAccepted(retryAfter: TimeInterval?)
    /// The credentials were missing or refused: HTTP 401.
    case authenticationRequired
    /// The caller may not do this: HTTP 403.
    case permissionDenied
    /// `-32009`: the agent does not speak protocol version 1.0 on this interface.
    case protocolVersionNotSupported
    /// `-32603`: the agent failed on its own side.
    case serverError
    /// A2A error code the specification does not define.
    case unrecognisedError(code: Int)
    /// The request did not complete: no connection, a timeout, or an answer that asks to be
    /// tried again (HTTP 408, 429, or a 5xx). Always retryable.
    case transportFailure
    /// An HTTP answer that is neither a JSON-RPC response nor one of the statuses above.
    case httpStatus(code: Int)
    /// The answer could not be read as what the specification says the method returns.
    case invalidResponse
    /// The server address or interface URL is not usable.
    case invalidURL
    /// The card was not where the server address says it is: HTTP 404.
    case agentCardNotFound
    /// The card names no interface this client can talk to.
    case unsupportedInterface
    /// A turn that is polled did not settle within the time the client allows.
    case timedOut

    // MARK: - LocalizedError

    var errorDescription: String? {
        switch self {
        case .taskNotFound:
            String(localized: "The agent no longer has this task.")
        case .taskNotCancelable:
            String(localized: "The task had already finished, so there was nothing to stop.")
        case .unsupportedOperation:
            String(localized: "The agent does not support this operation.")
        case .contentTypeNotSupported:
            String(localized: "The agent cannot take this kind of content.")
        case .invalidParameters:
            String(localized: "The agent refused the request. Try again with different content.")
        case .sendNotAccepted:
            String(localized: "The agent is still busy with the previous message.")
        case .authenticationRequired:
            String(localized: "The agent needs you to sign in.")
        case .permissionDenied:
            String(localized: "The agent did not allow this request.")
        case .protocolVersionNotSupported:
            String(localized: "The agent speaks a version of A2A that this app does not.")
        case .serverError:
            String(localized: "The agent ran into a problem. Try again.")
        case .unrecognisedError:
            String(localized: "The agent request failed.")
        case .transportFailure:
            String(localized: "The agent could not be reached. Check your connection and try again.")
        case .httpStatus:
            String(localized: "The agent returned an unexpected response.")
        case .invalidResponse:
            String(localized: "The agent returned a response that could not be read.")
        case .invalidURL:
            String(localized: "The agent address is not valid.")
        case .agentCardNotFound:
            String(localized: "There is no agent card at this address.")
        case .unsupportedInterface:
            String(localized: "The agent speaks only protocols this app does not support.")
        case .timedOut:
            String(localized: "The agent took too long to answer.")
        }
    }

    /// Whether repeating the same request can succeed without the user changing anything.
    var isRetryable: Bool {
        self == .transportFailure
    }

    // MARK: - Mapping

    /// The error for a JSON-RPC error code (specification 5.4 and 9.5).
    init(jsonRPCCode code: Int) {
        // Push notifications, the extended card and a required extension are all operations
        // this client does not offer. The agent's own answer that broke the specification
        // (-32006), and a server that could not read a request written to it (-32700, -32600),
        // cannot be relied on either way.
        if let error = Self.typedByCode[code] {
            self = error
        } else {
            self = .unrecognisedError(code: code)
        }
    }

    /// The codes that mean something to the user; every other one stays unrecognised.
    private static let typedByCode: [Int: A2AError] = [
        -32001: .taskNotFound,
        -32002: .taskNotCancelable,
        -32003: .unsupportedOperation,
        -32004: .unsupportedOperation,
        -32005: .contentTypeNotSupported,
        -32006: .invalidResponse,
        -32007: .unsupportedOperation,
        -32008: .unsupportedOperation,
        -32009: .protocolVersionNotSupported,
        -32601: .unsupportedOperation,
        -32602: .invalidParameters,
        -32603: .serverError,
        -32600: .invalidResponse,
        -32700: .invalidResponse
    ]

    /// The error for an HTTP status the server answered with instead of a JSON-RPC response.
    static func http(status: Int, isAgentCardRequest: Bool = false) -> A2AError {
        switch status {
        case 401: .authenticationRequired
        case 403: .permissionDenied
        case 404 where isAgentCardRequest: .agentCardNotFound
        case 408, 429, 500...: .transportFailure
        default: .httpStatus(code: status)
        }
    }

    /// The error for a failure of the transport itself, which never reached a usable answer.
    /// Cancellation is control flow and is handed on as it is. An `A2AError` a transport layer
    /// already chose is kept: the authenticated transport throws `.authenticationRequired` when it
    /// has no credential or the request leaves the agent's origin, and turning that into a
    /// retryable `.transportFailure` told the user to check their connection instead of signing in.
    static func transport(_ error: any Error) -> any Error {
        if let error = error as? A2AError { return error }
        if error is CancellationError { return error }
        if let urlError = error as? URLError {
            return urlError.code == .cancelled ? error : A2AError.transportFailure
        }
        return A2AError.transportFailure
    }
}
