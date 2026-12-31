//
//  AgentChatError.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Agent-chat errors after removal of the legacy kagent transport.
nonisolated enum AgentChatError: Error, LocalizedError, Sendable, Equatable {
    case unauthenticated
    case permissionDenied
    case notFound
    case failedPrecondition
    case sendNotAccepted(retryAfter: TimeInterval?)
    case unsupportedOperation
    case unavailable
    case deadlineExceeded
    case cancelled
    case invalidResponse
    case unknown
    case invalidConfiguration(ConfigurationProblem)

    /// Why a request never reached the server: the configuration is missing or wrong, or there is
    /// no token to sign the request with.
    nonisolated enum ConfigurationProblem: Equatable, Sendable {
        case missingServerURL
        case invalidServerURL
        case signedOut
    }

    var errorDescription: String? {
        switch self {
        case .unauthenticated:
            String(localized: "The agent needs you to sign in.")
        case .permissionDenied:
            String(localized: "The agent did not allow this request.")
        case .notFound:
            String(localized: "The agent could not find this item.")
        case .failedPrecondition:
            String(localized: "The agent cannot complete this request yet. Try again shortly.")
        case .sendNotAccepted:
            String(localized: "The agent is still busy with the previous message.")
        case .unsupportedOperation:
            String(localized: "The agent does not support this operation.")
        case .unavailable:
            String(localized: "The agent could not be reached. Check your connection and try again.")
        case .deadlineExceeded:
            String(localized: "The agent took too long to respond.")
        case .cancelled:
            String(localized: "The request was cancelled.")
        case .invalidResponse:
            String(localized: "The agent returned a response that could not be read.")
        case .unknown:
            String(localized: "The agent request failed.")
        case .invalidConfiguration(.missingServerURL):
            String(localized: "Enter the agent server URL in Settings.")
        case .invalidConfiguration(.invalidServerURL):
            String(localized: "The agent server URL is not valid.")
        case .invalidConfiguration(.signedOut):
            String(localized: "Sign in to the agent server from Settings.")
        }
    }

    var isRetryable: Bool {
        self == .unavailable || self == .deadlineExceeded
    }
}

extension AgentChatError {
    init(_ error: A2AError) {
        switch error {
        case .authenticationRequired: self = .unauthenticated
        case .permissionDenied: self = .permissionDenied
        case .taskNotFound, .agentCardNotFound: self = .notFound
        case .taskNotCancelable, .invalidParameters: self = .failedPrecondition
        case .sendNotAccepted(let retryAfter): self = .sendNotAccepted(retryAfter: retryAfter)
        case .unsupportedOperation: self = .unsupportedOperation
        case .transportFailure: self = .unavailable
        case .timedOut: self = .deadlineExceeded
        case .invalidResponse, .invalidURL: self = .invalidResponse
        default: self = .unknown
        }
    }

    /// The failure a thrown error reads as: the chat's own case, or the one the A2A client's
    /// error maps to. `nil` for any other error, which says nothing about what went wrong.
    init?(reading error: any Error) {
        if let chatError = error as? AgentChatError {
            self = chatError
        } else if let a2aError = error as? A2AError {
            self = AgentChatError(a2aError)
        } else {
            return nil
        }
    }
}
