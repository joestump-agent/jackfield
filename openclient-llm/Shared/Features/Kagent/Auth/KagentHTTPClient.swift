//
//  KagentURLSessionHTTPClient.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation

// The HTTP client kagent calls go through. A unary request refuses a redirect to another origin,
// so the bearer token is never presented to a different server. Streams use the default
// URLSession behaviour until a stream client can apply the same delegate.
// Safety: `redirectSafeSession` and `streamClient` are immutable; URLSession and
// URLSessionHTTPClient are thread-safe.
nonisolated final class KagentHTTPClient: HTTPClientInterface {
    // MARK: - Properties

    private let redirectSafeSession: URLSession
    private let streamClient = URLSessionHTTPClient()

    // MARK: - Init

    init(configuration: URLSessionConfiguration = .default) {
        redirectSafeSession = URLSession(
            configuration: configuration,
            delegate: ServerRequestRedirectDelegate.shared,
            delegateQueue: nil
        )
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
                    error: error ?? ConnectError(code: .unknown, message: "unexpected response"),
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
