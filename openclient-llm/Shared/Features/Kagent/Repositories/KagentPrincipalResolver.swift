//
//  KagentPrincipalResolver.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf

/// Resolves the signed-in principal through `kagent.api.v1.SystemService/GetCurrentUser`, which
/// also verifies that the server accepts the access token.
nonisolated enum KagentPrincipalResolver {
    static func resolve(client: any ProtocolClientInterface) async throws -> KagentPrincipal {
        let response = await Kagent_Api_V1_SystemServiceClient(client: client)
            .getCurrentUser(request: Kagent_Api_V1_GetCurrentUserRequest())
        guard case .success(let message) = response.result else {
            throw error(from: response)
        }
        return principal(from: message.claims.fields)
    }

    /// kagent reports the token's claims. The label prefers the handle, then the display name,
    /// then the email address.
    static func principal(from claims: [String: Google_Protobuf_Value]) -> KagentPrincipal {
        func string(_ name: String) -> String? {
            if case .stringValue(let value)? = claims[name]?.kind, !value.isEmpty { return value }
            return nil
        }
        return KagentPrincipal(
            id: string("sub"),
            label: string("preferred_username") ?? string("name") ?? string("email") ?? string("sub") ?? ""
        )
    }

    /// A rejected token means signing in again. A call that failed before any HTTP status means the
    /// server was never reached, which `KagentHTTPClient` reports with the `URLError` as the cause;
    /// any other failure is an answer from a server that could not report the user.
    private static func error(from response: ResponseMessage<Kagent_Api_V1_GetCurrentUserResponse>) -> KagentAuthError {
        guard let connectError = response.error else { return .principalUnavailable }
        if connectError.code == .unauthenticated { return .signInRequired }
        return connectError.exception is URLError ? .serverUnreachable : .principalUnavailable
    }
}
