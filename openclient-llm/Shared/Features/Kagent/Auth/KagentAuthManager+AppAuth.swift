//
//  KagentAuthManager+AppAuth.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import AppAuth
import Foundation

// MARK: - KagentPendingAuthorizationFlows

enum KagentPendingAuthorizationFlows {
    struct Flow {
        let session: any OIDExternalUserAgentSession
        let continuation: CheckedContinuation<AppAuthOIDCTokenSet, Error>
    }

    static var current: [String: Flow] = [:]
}

extension KagentAuthManager {
    nonisolated static func rejectedGrantError(from error: Error?) -> Error {
        guard let error else { return KagentAuthError.signInFailed }
        let rejections: [OIDErrorCodeOAuthToken] = [.invalidGrant, .invalidClient, .unauthorizedClient]
        let nsError = error as NSError
        guard nsError.domain == OIDOAuthTokenErrorDomain,
              rejections.contains(where: { $0.rawValue == nsError.code }) else { return error }
        return KagentAuthError.signInRequired
    }

    nonisolated static func signInError(from error: Error?) -> Error {
        guard let error else { return KagentAuthError.signInFailed }
        let nsError = error as NSError
        if nsError.domain == OIDGeneralErrorDomain {
            let cancellationCodes: [OIDErrorCode] = [.userCanceledAuthorizationFlow, .programCanceledAuthorizationFlow]
            if cancellationCodes.contains(where: { $0.rawValue == nsError.code }) {
                return KagentAuthError.signInCancelled
            }
        }
        return KagentAuthError.signInFailed
    }
}
