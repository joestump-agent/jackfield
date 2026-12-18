//
//  KagentHTTPClient.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

// The HTTP client kagent calls go through. A unary request refuses a redirect to another origin,
// so the bearer token is never presented to a different server. Streams follow redirects as
// URLSession does by default until a stream client can apply the same delegate.
// Safety: `redirectSafeSession` and `streamClient` are immutable; URLSession and
// URLSessionHTTPClient are thread-safe.
nonisolated final class KagentHTTPClient: HTTPClientInterface {
    // MARK: - Properties

    /// How long a stream may stay silent before the transport gives up on it. URLSession's default
    /// of one minute would end a turn whose agent is waiting on a slow tool.
    static let streamIdleTimeout: TimeInterval = 3600

    private let redirectSafeSession: URLSession
    private let streamClient: URLSessionHTTPClient

    // MARK: - Init

    init(configuration: URLSessionConfiguration = .default) {
        redirectSafeSession = URLSession(
            configuration: configuration,
            delegate: ServerRequestRedirectDelegate.shared,
            delegateQueue: nil
        )
        streamClient = URLSessionHTTPClient(configuration: Self.streamConfiguration(from: configuration))
    }

    /// The configuration of the stream session: the caller's, so a stream is stored no differently
    /// from a unary call, with the stream's idle timeout. The caller's own is left as it was.
    static func streamConfiguration(from configuration: URLSessionConfiguration) -> URLSessionConfiguration {
        let stream = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        stream.timeoutIntervalForRequest = streamIdleTimeout
        return stream
    }

    // MARK: - Public

    func unary(
        request: HTTPRequest<Data?>,
        onMetrics: @escaping @Sendable (HTTPMetrics) -> Void,
        onResponse: @escaping @Sendable (HTTPResponse) -> Void
    ) -> Cancelable {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.message
        for (name, values) in request.headers {
            urlRequest.setValue(values.joined(separator: ","), forHTTPHeaderField: name)
        }
        let task = redirectSafeSession.dataTask(with: urlRequest) { data, urlResponse, error in
            if let http = urlResponse as? HTTPURLResponse {
                onResponse(HTTPResponse(
                    code: Code.fromHTTPStatus(http.statusCode),
                    headers: formattedHeaders(of: http),
                    message: data,
                    trailers: [:],
                    error: error,
                    tracingInfo: .init(httpStatus: http.statusCode)
                ))
            } else {
                // No HTTP answer came back. Connect keeps a `ConnectError` it is handed and replaces
                // any other error, so the loading failure travels as the cause of one: a caller can
                // then tell a server that was never reached from one that answered with a failure.
                let urlError = error as? URLError
                let code: Code = switch urlError?.code {
                case .cancelled?: .canceled
                case .some: .unavailable
                case nil: .unknown
                }
                onResponse(HTTPResponse(
                    code: code,
                    headers: [:],
                    message: data,
                    trailers: [:],
                    error: ConnectError(
                        code: code,
                        message: error == nil ? "unexpected response" : nil,
                        exception: error
                    ),
                    tracingInfo: nil
                ))
            }
        }
        task.resume()
        return Cancelable { task.cancel() }
    }

    func stream(
        request: HTTPRequest<Data?>,
        responseCallbacks: ResponseCallbacks
    ) -> RequestCallbacks<Data> {
        streamClient.stream(request: request, responseCallbacks: responseCallbacks)
    }
}

private nonisolated func formattedHeaders(of response: HTTPURLResponse) -> Headers {
    response.allHeaderFields.reduce(into: Headers()) { headers, field in
        guard let name = (field.key as? String)?.lowercased() else { return }
        let value = (field.value as? String) ?? String(describing: field.value)
        headers[name, default: []].append(value.trimmingCharacters(in: .whitespaces))
    }
}
