//
//  MockKagentHTTPClient.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
@testable import openclient_llm

// `HTTPClientInterface` double that answers each unary request from a script and records what
// was sent. Streams are never expected in kagent transport tests.
// Safety: `requests` is only read or written while holding `lock`.
nonisolated final class MockKagentHTTPClient: HTTPClientInterface, @unchecked Sendable {
    // MARK: - Types

    typealias Responder = @Sendable (HTTPRequest<Data?>) -> HTTPResponse

    // MARK: - Properties

    private let lock = NSLock()
    private var requests: [HTTPRequest<Data?>] = []
    private var responders: [Responder]

    // MARK: - Init

    init(_ responders: [Responder]) {
        self.responders = responders
    }

    // MARK: - Public

    var recordedRequests: [HTTPRequest<Data?>] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    func unary(
        request: HTTPRequest<Data?>,
        onMetrics: @escaping @Sendable (HTTPMetrics) -> Void,
        onResponse: @escaping @Sendable (HTTPResponse) -> Void
    ) -> Cancelable {
        lock.lock()
        requests.append(request)
        let responder = responders.count > 1 ? responders.removeFirst() : responders.first
        lock.unlock()
        onResponse(responder?(request) ?? Self.response(status: 500))
        return Cancelable {}
    }

    func stream(
        request: HTTPRequest<Data?>,
        responseCallbacks: ResponseCallbacks
    ) -> RequestCallbacks<Data> {
        URLSessionHTTPClient().stream(request: request, responseCallbacks: responseCallbacks)
    }

    // MARK: - Responses

    static func response(status: Int, message: Data? = nil) -> HTTPResponse {
        HTTPResponse(
            code: Code.fromHTTPStatus(status),
            headers: status == 200 ? ["content-type": ["application/grpc-web+proto"]] : [:],
            message: message,
            trailers: [:],
            error: status == 200 ? nil : ConnectError(code: Code.fromHTTPStatus(status), message: "fixture"),
            tracingInfo: .init(httpStatus: status)
        )
    }

    /// A trailers-only gRPC-Web answer that carries the given `grpc-status` and no message.
    static func grpcWebTrailers(status: String) -> HTTPResponse {
        let trailers = Data("grpc-status: \(status)\r\ngrpc-message: rejected\r\n".utf8)
        let length = UInt32(trailers.count).bigEndian
        let body = Data([0x80]) + withUnsafeBytes(of: length) { Data($0) } + trailers
        return response(status: 200, message: body)
    }

    /// A gRPC-Web unary answer: the enveloped message followed by the enveloped trailers.
    static func grpcWebOK(_ message: some Message) -> HTTPResponse {
        func envelope(_ payload: Data, trailers: Bool) -> Data {
            let length = UInt32(payload.count).bigEndian
            return Data([trailers ? 0x80 : 0x00])
                + withUnsafeBytes(of: length) { Data($0) }
                + payload
        }
        let body = envelope((try? message.serializedData()) ?? Data(), trailers: false)
            + envelope(Data("grpc-status: 0\r\n".utf8), trailers: true)
        return response(status: 200, message: body)
    }
}
