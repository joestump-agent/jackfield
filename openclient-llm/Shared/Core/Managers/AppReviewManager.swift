//
//  AppReviewManager.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 09/08/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import StoreKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - AppReviewManagerProtocol

@MainActor
protocol AppReviewManagerProtocol {
    /// Records a positive moment and asks StoreKit for a review only when the throttle allows it.
    func requestReview()
}

// MARK: - AppReviewThrottle

/// Decides whether a positive moment is allowed to become a review prompt.
///
/// Every call records one positive moment. A prompt is allowed only after enough moments since the
/// last prompt, a minimum time since the first recorded moment, a long gap since the last prompt,
/// and never twice for the same app version. StoreKit applies its own limit on top of this.
struct AppReviewThrottle {
    // MARK: - Properties

    static let minimumEventCount = 10
    static let minimumDaysSinceFirstEvent = 7
    static let minimumDaysBetweenPrompts = 120

    private enum Keys {
        static let eventCount = "appReview.eventCount"
        static let firstEventDate = "appReview.firstEventDate"
        static let lastPromptDate = "appReview.lastPromptDate"
        static let lastPromptVersion = "appReview.lastPromptVersion"
    }

    private let defaults: UserDefaults
    private let appVersion: String?
    private let now: () -> Date

    // MARK: - Init

    init(
        defaults: UserDefaults = AppDataLocation.defaults,
        appVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.appVersion = appVersion
        self.now = now
    }

    // MARK: - Public functions

    /// Records a positive moment and returns whether a review prompt may be shown now.
    /// A `true` result is treated as the prompt having been shown and resets the throttle.
    func recordEventAndCheckPrompt() -> Bool {
        let currentDate = now()
        if defaults.object(forKey: Keys.firstEventDate) == nil {
            defaults.set(currentDate, forKey: Keys.firstEventDate)
        }
        let eventCount = defaults.integer(forKey: Keys.eventCount) + 1
        defaults.set(eventCount, forKey: Keys.eventCount)

        guard eventCount >= Self.minimumEventCount,
              let firstEventDate = defaults.object(forKey: Keys.firstEventDate) as? Date,
              days(from: firstEventDate, to: currentDate) >= Self.minimumDaysSinceFirstEvent else {
            return false
        }
        if let lastPromptDate = defaults.object(forKey: Keys.lastPromptDate) as? Date,
           days(from: lastPromptDate, to: currentDate) < Self.minimumDaysBetweenPrompts {
            return false
        }
        if let appVersion, defaults.string(forKey: Keys.lastPromptVersion) == appVersion {
            return false
        }

        defaults.set(0, forKey: Keys.eventCount)
        defaults.set(currentDate, forKey: Keys.lastPromptDate)
        defaults.set(appVersion, forKey: Keys.lastPromptVersion)
        return true
    }

    // MARK: - Private functions

    private func days(from start: Date, to end: Date) -> Int {
        Int(end.timeIntervalSince(start) / 86_400)
    }
}

// MARK: - AppReviewManager

@MainActor
struct AppReviewManager: AppReviewManagerProtocol {
    // MARK: - Public functions

    func requestReview() {
        guard !Constants.App.isMacOSDMG else { return }
        guard AppReviewThrottle().recordEventAndCheckPrompt() else { return }
#if os(iOS)
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            LogManager.warning("App review request skipped: no active window scene")
            return
        }
        AppStore.requestReview(in: scene)
#elseif os(macOS)
        guard let viewController = (NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow)?
            .contentViewController else {
            LogManager.warning("App review request skipped: no active view controller")
            return
        }
        AppStore.requestReview(in: viewController)
#endif
    }
}
