//
//  KagentConnectClientFactory.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

/// Builds the Connect client every kagent call goes through: gRPC-Web under `<base>/api`, with
/// the bearer token attached by `KagentAuthInterceptor`.
///
/// A call an interceptor refuses, such as a signed-out refresh, completes with `code == .ok` and
/// the failure in `ResponseMessage.result`; callers must inspect `result`, not `code`.
nonisolated enum KagentConnectClientFactory {
    nonisolated static let timeout: TimeInterval = 30

    /// `<base>/api`: every kagent RPC path is appended to this host.
    static func apiHost(for baseURL: URL) -> String {
        baseURL.appendingPathComponent("api").absoluteString
    }

    /// - parameter timeout: Sent to the server and enforced on the client. Connect applies it to
    ///   streams too, cancelling an open stream when it elapses, so a turn that may run for
    ///   minutes passes `nil`.
    /// - parameter httpClient: Replaces `KagentHTTPClient` when a caller supplies its own transport,
    ///   a test double in practice.
    static func makeClient(
        baseURL: URL,
        tokenProvider: any KagentAccessTokenProvider,
        sessionConfiguration: URLSessionConfiguration = .ephemeral,
        httpClient: (any HTTPClientInterface)? = nil,
        timeout: TimeInterval? = KagentConnectClientFactory.timeout
    ) -> ProtocolClient {
        ProtocolClient(
            httpClient: KagentWholeBodyHTTPClient(
                underlying: httpClient ?? KagentHTTPClient(configuration: sessionConfiguration)
            ),
            config: ProtocolClientConfig(
                host: apiHost(for: baseURL),
                networkProtocol: .grpcWeb,
                codec: ProtoCodec(),
                timeout: timeout,
                interceptors: [KagentAuthInterceptor.factory(
                    tokenProvider: tokenProvider,
                    allowedOrigin: KagentServerAddress.origin(of: baseURL)
                )]
            )
        )
    }
}
