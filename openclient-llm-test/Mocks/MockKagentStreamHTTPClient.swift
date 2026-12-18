//
//  MockKagentStreamHTTPClient.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
@testable import openclient_llm

// Safety: `requests`, `sentFrames`, `callbacks`, and `cancelCount` are only read or written
// while holding `lock`.
/// `HTTPClientInterface` double for A2A streams. It records the request and the enveloped
/// frames the client sends, then answers the first frame with the scripted gRPC-Web frames and
/// closes the stream, so a test never reaches a network.
nonisolated final class MockKagentStreamHTTPClient: HTTPClientInterface, @unchecked Sendable {
    // MARK: - Properties

    /// Raw `StreamResponse` bytes, each already enveloped as a gRPC-Web data frame.
    private let scriptedFrames: [Data]
    private let closeCode: Code
    /// The error the stream closes with, carrying its status details when the test scripts any.
    private let closeError: ConnectError?
    private let lock = NSLock()
    private var requests: [HTTPRequest<Data?>] = []
    private var sentFrames: [Data] = []
    private var callbacks: ResponseCallbacks?
    private var cancelCount = 0

    var recordedRequests: [HTTPRequest<Data?>] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    /// The enveloped request frames the client wrote.
    var recordedFrames: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return sentFrames
    }

    var recordedCancelCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return cancelCount
    }

    // MARK: - Init

    /// - parameter frames: The enveloped data frames the server sends, as recorded.
    /// - parameter closeCode: The status the stream closes with.
    /// - parameter closeError: The error to close with, whose code and details arrive in the
    ///   completion frame as the server sent them. Unscripted, a failed close carries a plain
    ///   error of its code, with no details.
    init(frames: [Data], closeCode: Code = .ok, closeError: ConnectError? = nil) {
        scriptedFrames = frames
        self.closeCode = closeCode
        self.closeError = closeError ?? (closeCode == .ok ? nil : ConnectError(code: closeCode, message: "fixture"))
    }

    convenience init(responses: [Lf_A2a_V1_StreamResponse] = [], closeCode: Code = .ok) {
        self.init(frames: responses.map(Self.frame), closeCode: closeCode)
    }

    /// One whole gRPC-Web data frame.
    static func frame(for response: Lf_A2a_V1_StreamResponse) -> Data {
        envelope((try? response.serializedData()) ?? Data())
    }

    /// A frame cut short in its message, as a dropped connection leaves it.
    static func truncatedFrame(for response: Lf_A2a_V1_StreamResponse) -> Data {
        Data(frame(for: response).dropLast(2))
    }

    // MARK: - Public

    func unary(
        request: HTTPRequest<Data?>,
        onMetrics: @escaping @Sendable (HTTPMetrics) -> Void,
        onResponse: @escaping @Sendable (HTTPResponse) -> Void
    ) -> Cancelable {
        onResponse(MockKagentHTTPClient.response(status: 500))
        return Cancelable {}
    }

    func stream(
        request: HTTPRequest<Data?>,
        responseCallbacks: ResponseCallbacks
    ) -> RequestCallbacks<Data> {
        lock.lock()
        requests.append(request)
        callbacks = responseCallbacks
        lock.unlock()
        return RequestCallbacks(
            cancel: { [self] in
                lock.lock()
                cancelCount += 1
                lock.unlock()
            },
            sendData: { [self] frame in
                answer(frame)
            },
            sendClose: {}
        )
    }

    // MARK: - Private

    /// Answers the first request frame with the whole scripted response.
    private func answer(_ frame: Data) {
        lock.lock()
        let isFirst = sentFrames.isEmpty
        sentFrames.append(frame)
        let callbacks = callbacks
        lock.unlock()
        guard isFirst, let callbacks else { return }
        callbacks.receiveResponseHeaders(["content-type": ["application/grpc-web+proto"]])
        for scripted in scriptedFrames {
            callbacks.receiveResponseData(scripted)
        }
        callbacks.receiveClose(closeCode, [:], closeError)
    }

    private static func envelope(_ payload: Data) -> Data {
        let length = UInt32(payload.count).bigEndian
        return Data([0x00]) + withUnsafeBytes(of: length) { Data($0) } + payload
    }
}
