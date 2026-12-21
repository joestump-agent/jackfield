//
//  A2ATestStubs.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation
@testable import openclient_llm

@MainActor
final class StubA2AAgentStore: A2AAgentStoreProtocol {
    var agents: [A2AAgentRecord] = []

    func listAgents() -> [A2AAgentRecord] { agents }
    func save(_ agent: A2AAgentRecord) { agents.append(agent) }
    func delete(agentID: String) { agents.removeAll { $0.id == agentID } }
    func repository(for agent: A2AAgentRecord) -> any A2ARepository { fatalError() }
    func header(for agent: A2AAgentRecord) async throws -> A2ARequestHeader? { nil }
}
