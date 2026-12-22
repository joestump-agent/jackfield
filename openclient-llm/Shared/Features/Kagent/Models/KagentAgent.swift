//
//  KagentAgent.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// An agent of the signed-in kagent server, from `AgentService.ListAgents`.
///
/// kagent's `Agent` carries no description or model of its own: both live on its template. They
/// are present only when the agent defines its template inline; an agent that references a
/// shared `AgentTemplate` by name reports nothing here.
nonisolated struct KagentAgentSummary: Equatable, Identifiable, Sendable, Codable {
    /// `namespace/name`, the identifier every call refers to the agent by.
    let id: String
    let namespace: String
    let name: String
    /// The inline template's description, when it has one.
    let description: String?
    /// The name of the model configuration the inline template selects, when it names one.
    let modelName: String?

    init(id: String, namespace: String, name: String, description: String? = nil, modelName: String? = nil) {
        self.id = id
        self.namespace = namespace
        self.name = name
        self.description = description
        self.modelName = modelName
    }

    init(a2a agent: A2AAgentRecord) {
        id = agent.id
        namespace = ""
        name = agent.name
        description = agent.description
        modelName = nil
    }
}

/// One agent from `AgentService.GetAgent`: its list fields plus what only the detail exposes.
nonisolated struct KagentAgentDetail: Equatable, Identifiable, Sendable {
    let id: String
    let namespace: String
    let name: String
    let description: String?
    let modelName: String?
    /// The API version and kind of the resource kagent returned, for example `v1alpha3`.
    let apiVersion: String
    let kind: String
    /// The name of the shared `AgentTemplate` the agent references, or `nil` when inline.
    let templateName: String?
    /// The name of the harness the agent runs on.
    let harnessName: String?
    /// The revision a new session of this agent runs.
    let preparedRevision: String?
    /// Whether the agent's `Ready` condition is `True`.
    let isReady: Bool

    var summary: KagentAgentSummary {
        KagentAgentSummary(id: id, namespace: namespace, name: name, description: description, modelName: modelName)
    }
}
