//
//  KagentAgentsTabViewTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import UIKit
import XCTest
@testable import openclient_llm

/// The tab on screen: what the beat that asks what is running is bound to.
@MainActor
final class KagentAgentsTabViewTests: XCTestCase {
    // MARK: - Tests

    func test_view_anAgentsChatsPushed_keepsAskingWhatIsRunning() async {
        // Given: the tab on screen, asking what is running on a beat short enough to count.
        let repository = ScriptedKagentRepository()
        repository.willList(agents: Self.agents)
        let sut = KagentAgentsTabViewModel(
            makeRepository: { repository },
            isSignedIn: { true },
            activeSessionsInterval: .milliseconds(20),
            conversationRepository: MockConversationRepository(),
            connectivity: MockKagentConnectivityMonitor()
        )
        let window = show(sut)
        await waitUntil { sut.isPollingActiveSessions }
        await waitUntil { repository.recordedActiveSessionAgentIDs.count >= Self.agents.count }

        // When: an agent's chats are pushed over the list.
        sut.openAgent = Self.agents[0]
        let readsWhenPushed = repository.recordedActiveSessionAgentIDs.count
        try? await Task.sleep(for: .milliseconds(500))

        // Then: the beat went on under the pushed screen, which is where its answer is shown.
        XCTAssertGreaterThanOrEqual(
            repository.recordedActiveSessionAgentIDs.count, readsWhenPushed + 2 * Self.agents.count
        )
        XCTAssertTrue(sut.isPollingActiveSessions)

        // When the tab itself goes away.
        window.rootViewController = nil
        try? await Task.sleep(for: .milliseconds(100))

        // Then: the beat stops, and nothing asked for it.
        XCTAssertFalse(sut.isPollingActiveSessions)
        let readsWhenHidden = repository.recordedActiveSessionAgentIDs.count
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(repository.recordedActiveSessionAgentIDs.count, readsWhenHidden)
    }

    // MARK: - Private

    private static let agents = [
        KagentAgentSummary(id: "default/reviewer", namespace: "default", name: "Reviewer"),
        KagentAgentSummary(id: "team-support/support", namespace: "team-support", name: "Support")
    ]

    /// Shows the tab in a window of the test host, which is what makes its view appear.
    private func show(_ viewModel: KagentAgentsTabViewModel) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = UIHostingController(rootView: KagentAgentsTabView(viewModel: viewModel))
        window.makeKeyAndVisible()
        return window
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition(), clock.now < deadline {
            await Task.yield()
        }
        XCTAssertTrue(condition(), "The tab did not reach the expected state", file: file, line: line)
    }
}
