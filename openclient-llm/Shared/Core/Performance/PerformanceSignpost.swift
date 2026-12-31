//
//  PerformanceSignpost.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/30/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import OSLog

/// The app's signpost intervals, read in Instruments under the bundle's subsystem and the
/// "Performance" category. Names are fixed and carry no user data, so they stay on in Release.
///
/// Work inside one function uses `start` and `defer { span.end() }`. An interval that begins in one
/// type and ends in another uses `begin` and `end`, which keep at most one open interval per name.
nonisolated enum PerformanceSignpost {
    // MARK: - Supporting Types

    enum Interval: Hashable, Sendable, CaseIterable {
        /// A chat tapped in the drawer until its transcript appears.
        case chatOpen
        /// Send until the first text of the reply is in the chat's state.
        case firstToken
        /// One batch of streamed text applied to the chat's state.
        case streamFlush
        /// One reload of the chat history.
        case historyReload
        /// One save, from the repository call to the stored chat.
        case conversationSave
        /// One iCloud synchronization of the library.
        case cloudSync
        /// App launch until the composer appears.
        case launch

        var name: StaticString {
            switch self {
            case .chatOpen: "Chat Open"
            case .firstToken: "First Token"
            case .streamFlush: "Stream Flush"
            case .historyReload: "History Reload"
            case .conversationSave: "Conversation Save"
            case .cloudSync: "iCloud Sync"
            case .launch: "Launch"
            }
        }
    }

    struct Span: Sendable {
        fileprivate let interval: Interval
        fileprivate let state: OSSignpostIntervalState

        func end() {
            signposter.endInterval(interval.name, state)
        }
    }

    // MARK: - Properties

    private static let signposter = OSSignposter(
        subsystem: Bundle.main.bundleIdentifier ?? "wtf.stump.jackfield", category: "Performance"
    )
    private static let openSpans = LockedBox<[Interval: Span]>([:])

    // MARK: - Public

    static func start(_ interval: Interval) -> Span {
        Span(interval: interval, state: signposter.beginInterval(interval.name, id: signposter.makeSignpostID()))
    }

    /// Opens `interval`, closing as abandoned one that never reached its end.
    static func begin(_ interval: Interval) {
        let span = start(interval)
        abandon(openSpans.withValue { $0.updateValue(span, forKey: interval) })
    }

    /// Closes the open `interval`. Does nothing when none is open.
    static func end(_ interval: Interval) {
        openSpans.withValue { $0.removeValue(forKey: interval) }?.end()
    }

    /// Closes the open `interval` marked "abandoned", for work that stopped before its end.
    static func cancel(_ interval: Interval) {
        abandon(openSpans.withValue { $0.removeValue(forKey: interval) })
    }

    static func isOpen(_ interval: Interval) -> Bool {
        openSpans.withValue { $0[interval] != nil }
    }

    // MARK: - Private

    private static func abandon(_ span: Span?) {
        guard let span else { return }
        signposter.endInterval(span.interval.name, span.state, "abandoned")
    }
}
