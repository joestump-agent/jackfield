//
//  KagentError.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Agent-chat errors after removal of the legacy kagent transport.
nonisolated enum KagentError: Error, LocalizedError, Sendable, Equatable {
    case unauthenticated
    case permissionDenied
    case notFound
    case failedPrecondition
    case unavailable
    case deadlineExceeded
    case cancelled
    case invalidResponse
    case unknown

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
        }
    }

    var isRetryable: Bool {
        self == .unavailable || self == .deadlineExceeded
    }
}

extension KagentError {
    init(_ error: A2AError) {
        switch error {
        case .authenticationRequired: self = .unauthenticated
        case .permissionDenied: self = .permissionDenied
        case .taskNotFound, .agentCardNotFound: self = .notFound
        case .taskNotCancelable, .invalidParameters: self = .failedPrecondition
        case .transportFailure: self = .unavailable
        case .timedOut: self = .deadlineExceeded
        case .invalidResponse, .invalidURL: self = .invalidResponse
        default: self = .unknown
        }
    }
}
