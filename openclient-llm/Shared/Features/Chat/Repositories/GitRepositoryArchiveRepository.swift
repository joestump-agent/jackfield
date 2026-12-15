//
//  GitRepositoryArchiveRepository.swift
//  openclient-llm
//
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// A repository archive as the host served it.
nonisolated struct GitRepositoryArchive: Equatable, Sendable {
    let data: Data
    /// The ref the archive was made from, or nil when the host chose its default branch.
    let ref: String?
}

/// Why a repository could not be downloaded, in words for the person importing it.
nonisolated enum GitRepositoryDownloadError: LocalizedError, Equatable {
    case notFound
    case accessDenied
    case tokenRejected
    case rateLimited
    case tooLarge
    case unexpectedStatus(Int)
    case unexpectedResponse
    case unreachable

    var errorDescription: String? {
        switch self {
        case .notFound:
            String(localized: """
                The repository or ref was not found. If the repository is private, add an access token that can read it.
                """)
        case .accessDenied:
            String(localized: "The host needs an access token to download this repository.")
        case .tokenRejected:
            String(localized: "The host refused the access token. Check that it can read this repository.")
        case .rateLimited:
            String(localized: "The host is limiting requests. Try again later, or add an access token.")
        case .tooLarge:
            String(localized: "The repository archive is larger than 50 MB, so it was not read.")
        case .unexpectedStatus(let status):
            String(localized: "The host answered with status \(status).")
        case .unexpectedResponse:
            String(localized: "The host's answer could not be read.")
        case .unreachable:
            String(localized: "The host could not be reached. Check the address and your connection.")
        }
    }
}

protocol GitRepositoryArchiveRepositoryProtocol: Sendable {
    func downloadArchive(
        of location: GitRepositoryLocation,
        ref: String?,
        accessToken: String?
    ) async throws -> GitRepositoryArchive
}

/// Downloads repository archives straight from the Git host, without the LiteLLM server.
nonisolated struct GitRepositoryArchiveRepository: GitRepositoryArchiveRepositoryProtocol {
    /// No cookies or cache: archives and tokens stay in memory for the one request.
    static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 180
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private let session: URLSession

    init(session: URLSession = Self.sharedSession) {
        self.session = session
    }

    func downloadArchive(
        of location: GitRepositoryLocation,
        ref: String?,
        accessToken: String?
    ) async throws -> GitRepositoryArchive {
        var resolvedRef = ref
        if resolvedRef == nil, location.kind == .gitea {
            resolvedRef = try await giteaDefaultBranch(of: location, accessToken: accessToken)
        }
        guard let url = location.archiveURL(ref: resolvedRef) else {
            throw GitRepositoryDownloadError.unexpectedResponse
        }
        let request = makeRequest(url, location: location, accessToken: accessToken)
        LogManager.network("→ GET repository archive from \(location.host)")
        let data = try await download(request, hasToken: accessToken != nil, limit: SkillArchive.maximumRepositoryBytes)
        LogManager.network("← repository archive from \(location.host) \(data.count) bytes")
        return GitRepositoryArchive(data: data, ref: resolvedRef)
    }
}

// MARK: - Requests

private nonisolated extension GitRepositoryArchiveRepository {
    nonisolated struct GiteaRepository: Decodable {
        let defaultBranch: String
    }

    func giteaDefaultBranch(of location: GitRepositoryLocation, accessToken: String?) async throws -> String {
        guard let url = location.giteaRepositoryURL else { throw GitRepositoryDownloadError.unexpectedResponse }
        var request = makeRequest(url, location: location, accessToken: accessToken)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data = try await download(request, hasToken: accessToken != nil, limit: 1_024 * 1_024)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let repository = try? decoder.decode(GiteaRepository.self, from: data),
              let branch = try? GitRepositoryLocation.normalizedRef(repository.defaultBranch) else {
            throw GitRepositoryDownloadError.unexpectedResponse
        }
        return branch
    }

    func makeRequest(_ url: URL, location: GitRepositoryLocation, accessToken: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if location.kind == .github {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        }
        if let accessToken {
            let header = location.authorizationHeader(token: accessToken)
            request.setValue(header.value, forHTTPHeaderField: header.field)
        }
        return request
    }

    /// Reads the response body, giving up as soon as it passes `limit`.
    func download(_ request: URLRequest, hasToken: Bool, limit: Int) async throws -> Data {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: GitArchiveRedirectDelegate.shared)
        } catch {
            throw Self.mapped(error)
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            bytes.task.cancel()
            throw GitRepositoryDownloadError.unexpectedResponse
        }
        guard httpResponse.statusCode == 200 else {
            bytes.task.cancel()
            LogManager.warning("Repository download answered HTTP \(httpResponse.statusCode)")
            throw Self.statusError(httpResponse.statusCode, hasToken: hasToken)
        }
        guard httpResponse.expectedContentLength <= Int64(limit) else {
            bytes.task.cancel()
            throw GitRepositoryDownloadError.tooLarge
        }
        var buffer: [UInt8] = []
        buffer.reserveCapacity(max(0, Int(httpResponse.expectedContentLength)))
        do {
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count > limit {
                    bytes.task.cancel()
                    throw GitRepositoryDownloadError.tooLarge
                }
            }
        } catch let error as GitRepositoryDownloadError {
            throw error
        } catch {
            throw Self.mapped(error)
        }
        return Data(buffer)
    }

    static func statusError(_ status: Int, hasToken: Bool) -> GitRepositoryDownloadError {
        switch status {
        case 401, 403: hasToken ? .tokenRejected : .accessDenied
        case 404: .notFound
        case 429: .rateLimited
        default: .unexpectedStatus(status)
        }
    }

    /// A cancelled download stays a cancellation, so the screen does not report it as a failure.
    static func mapped(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let urlError = error as? URLError {
            return urlError.code == .cancelled ? CancellationError() : GitRepositoryDownloadError.unreachable
        }
        return GitRepositoryDownloadError.unreachable
    }
}

// MARK: - Redirects

/// Follows HTTPS redirects only, and drops the access token when a redirect leaves the host it was meant for.
///
/// GitHub answers an archive request with a redirect to `codeload.github.com`, which needs no token.
nonisolated final class GitArchiveRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = GitArchiveRedirectDelegate()
    static let credentialHeaders = ["Authorization", "PRIVATE-TOKEN"]

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(Self.redirect(request, from: task.originalRequest?.url))
    }

    static func redirect(_ request: URLRequest, from source: URL?) -> URLRequest? {
        guard request.url?.scheme?.lowercased() == "https" else { return nil }
        guard !ServerRequestRedirectDelegate.hasSameOrigin(source, request.url) else { return request }
        var stripped = request
        for header in credentialHeaders {
            stripped.setValue(nil, forHTTPHeaderField: header)
        }
        return stripped
    }
}
