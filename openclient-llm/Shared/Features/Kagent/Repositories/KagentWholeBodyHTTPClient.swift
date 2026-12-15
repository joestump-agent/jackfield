//
//  KagentWholeBodyHTTPClient.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

/// Wraps the HTTP client kagent calls go through so that a unary answer which did not arrive
/// whole fails the call. Connect 1.2.3 trusts the length a gRPC-Web frame announces without
/// checking the body holds it, so a connection dropped inside a frame would trap and take the
/// app down instead of returning an error. Streams buffer until a frame is complete and need no
/// guard: a cut stream ends through the close callback.
nonisolated struct KagentWholeBodyHTTPClient: HTTPClientInterface {
    nonisolated static let framePrefixLength = 5

    private let underlying: any HTTPClientInterface

    init(underlying: any HTTPClientInterface) {
        self.underlying = underlying
    }

    // MARK: - HTTPClientInterface

    func unary(
        request: HTTPRequest<Data?>,
        onMetrics: @escaping @Sendable (HTTPMetrics) -> Void,
        onResponse: @escaping @Sendable (HTTPResponse) -> Void
    ) -> Cancelable {
        underlying.unary(request: request, onMetrics: onMetrics) { response in
            onResponse(Self.wholeBodyResponse(response))
        }
    }

    func stream(
        request: HTTPRequest<Data?>,
        responseCallbacks: ResponseCallbacks
    ) -> RequestCallbacks<Data> {
        underlying.stream(request: request, responseCallbacks: responseCallbacks)
    }

    // MARK: - Bodies

    /// A successful status whose body a transport error or a short frame makes unreadable
    /// becomes a failed answer. Anything else passes through unchanged.
    static func wholeBodyResponse(_ response: HTTPResponse) -> HTTPResponse {
        guard response.code == .ok else { return response }
        let failure: Code? = if response.error != nil {
            .unavailable
        } else if !isWhole(response.message) {
            .unknown
        } else {
            nil
        }
        guard let failure else { return response }
        return HTTPResponse(
            code: failure,
            headers: response.headers,
            message: nil,
            trailers: [:],
            error: ConnectError(code: failure, message: "kagent response was not delivered whole", exception: nil),
            tracingInfo: response.tracingInfo
        )
    }

    /// Whether every frame in a gRPC-Web body is present up to its announced length.
    static func isWhole(_ body: Data?) -> Bool {
        let bytes = [UInt8](body ?? Data())
        var offset = 0
        while offset < bytes.count {
            guard bytes.count - offset >= framePrefixLength else { return false }
            let length = bytes[(offset + 1)..<(offset + framePrefixLength)].reduce(UInt32(0)) {
                ($0 << 8) | UInt32($1)
            }
            guard bytes.count - offset - framePrefixLength >= Int(length) else { return false }
            offset += framePrefixLength + Int(length)
        }
        return true
    }
}
