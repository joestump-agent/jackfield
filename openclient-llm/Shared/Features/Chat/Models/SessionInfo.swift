//
//  SessionInfo.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

nonisolated struct SessionInfoRow: Equatable, Sendable, Identifiable {
    let label: String
    let value: String
    let url: URL?

    var id: String { label }
}

nonisolated struct SessionInfoSection: Equatable, Sendable, Identifiable {
    let title: String
    let rows: [SessionInfoRow]

    var id: String { title }
}

nonisolated struct SessionInfo: Equatable, Sendable {
    let localID: UUID
    let agentID: String?
    let agentCardURL: String?
    var sections: [SessionInfoSection]

    var loadIdentifier: String {
        "\(localID.uuidString)/\(agentID ?? "")/\(agentCardURL ?? "")"
    }
}

@MainActor
struct ModelSessionInfoInput {
    let localID: UUID
    let conversation: Conversation?
    let messages: [ChatMessage]
    let selectedModel: LLMModel?
    let storedModelID: String
    let configuration: ChatModelConfiguration
    let contextUsage: ContextUsage?
    let showsTokenUsage: Bool
    let isPrivate: Bool
}

@MainActor
struct AgentSessionInfoInput {
    let localID: UUID
    let conversation: Conversation?
    let messages: [ChatMessage]
    let agent: A2AAgentSummary
    let record: A2AAgentRecord?
    let contextID: String?
    let taskID: String?
    let currentTokenUsage: TokenUsage?
    let showsTokenUsage: Bool
}

@MainActor
enum SessionInfoProjection {
    private static let maximumTextLength = 2_048
    private static let maximumListItems = 50

    static func model(input: ModelSessionInfoInput) -> SessionInfo {
        let localID = input.localID
        let conversation = input.conversation
        let messages = input.messages
        let selectedModel = input.selectedModel
        let storedModelID = input.storedModelID
        let configuration = input.configuration
        let contextUsage = input.contextUsage
        let showsTokenUsage = input.showsTokenUsage
        let isPrivate = input.isPrivate
        var sections = baseSections(localID: localID, conversation: conversation, isPrivate: isPrivate)
        sections.append(targetSection(
            targetName: selectedModel?.displayName,
            storedModelID: storedModelID,
            serverID: conversation?.serverId
        ))
        if let selectedModel {
            sections.append(effectiveModelSection(selectedModel))
        }
        sections.append(parametersSection(configuration.parameters))
        sections.append(contextSection(
            conversation: conversation,
            contextWindowTokens: configuration.contextWindowTokens ?? conversation?.contextWindowTokens,
            contextUsage: contextUsage,
            showsTokenUsage: showsTokenUsage
        ))
        sections.append(contentsOf: tokenUsageSections(
            messages: messages,
            currentTokenUsage: nil,
            showsTokenUsage: showsTokenUsage
        ))
        return SessionInfo(
            localID: localID,
            agentID: nil,
            agentCardURL: nil,
            sections: sections.filter { !$0.rows.isEmpty }
        )
    }

    static func agent(input: AgentSessionInfoInput) -> SessionInfo {
        let localID = input.localID
        let conversation = input.conversation
        let messages = input.messages
        let agent = input.agent
        let record = input.record
        let contextID = input.contextID
        let taskID = input.taskID
        let currentTokenUsage = input.currentTokenUsage
        let showsTokenUsage = input.showsTokenUsage
        let storedModelID = conversation?.modelId ?? Conversation.agentModelID(for: agent.id)
        var sections = baseSections(localID: localID, conversation: conversation, isPrivate: false)
        sections.append(targetSection(
            targetName: record?.name ?? agent.name,
            storedModelID: storedModelID,
            serverID: nil
        ))
        sections.append(agentSection(agent: agent, record: record, contextID: contextID, taskID: taskID))
        sections.append(contextSection(
            conversation: conversation,
            contextWindowTokens: conversation?.contextWindowTokens,
            contextUsage: nil,
            showsTokenUsage: showsTokenUsage
        ))
        sections.append(contentsOf: tokenUsageSections(
            messages: messages,
            currentTokenUsage: currentTokenUsage,
            showsTokenUsage: showsTokenUsage
        ))
        return SessionInfo(
            localID: localID,
            agentID: bounded(record?.id ?? agent.id),
            agentCardURL: record.map { bounded($0.cardURL) },
            sections: sections.filter { !$0.rows.isEmpty }
        )
    }

    static func organizationSection(
        snapshot: ConversationFolderSnapshot,
        conversationID: UUID
    ) -> SessionInfoSection {
        guard let folderID = snapshot.folderID(for: conversationID),
              let folder = snapshot.folders.first(where: { $0.id == folderID }) else {
            return SessionInfoSection(
                title: String(localized: "Project"),
                rows: [row(String(localized: "Project"), String(localized: "Unfiled"))]
            )
        }
        return SessionInfoSection(
            title: String(localized: "Project"),
            rows: [
                row(String(localized: "Project"), folder.name),
                row(String(localized: "Folder ID"), folder.id.uuidString)
            ]
        )
    }

    static func currentCardSection(_ card: A2AAgentCard) -> SessionInfoSection {
        var rows: [SessionInfoRow] = [
            row(String(localized: "Name"), card.name),
            row(String(localized: "Version"), card.version)
        ]
        if !card.description.isEmpty {
            rows.append(row(String(localized: "Description"), card.description))
        }
        for (index, interface) in card.supportedInterfaces.prefix(maximumListItems).enumerated() {
            var value = "\(interface.protocolBinding) \(interface.protocolVersion)\n\(interface.url)"
            if !interface.tenant.isEmpty {
                value += "\n\(String(localized: "Tenant")): \(interface.tenant)"
            }
            rows.append(row(String(localized: "Interface \(index + 1)"), value))
        }
        rows.append(row(String(localized: "Capabilities"), capabilitiesText(card.capabilities)))
        for (index, cardExtension) in card.capabilities.extensions.prefix(maximumListItems).enumerated() {
            var value = "\(cardExtension.uri)\n\(cardExtension.description)"
            value += "\n\(String(localized: "Required")): \(yesNo(cardExtension.isRequired))"
            rows.append(row(String(localized: "Extension \(index + 1)"), value))
        }
        if !card.defaultInputModes.isEmpty {
            rows.append(row(String(localized: "Default input modes"), list(card.defaultInputModes)))
        }
        if !card.defaultOutputModes.isEmpty {
            rows.append(row(String(localized: "Default output modes"), list(card.defaultOutputModes)))
        }
        if let documentation = card.documentationURL {
            rows.append(row(
                String(localized: "Documentation"),
                documentation.absoluteString,
                url: documentation
            ))
        }
        for (index, skill) in card.skills.prefix(maximumListItems).enumerated() {
            rows.append(row(
                String(localized: "Skill \(index + 1)"),
                skillText(name: skill.name, description: skill.description, tags: skill.tags)
            ))
        }
        return SessionInfoSection(title: String(localized: "Current Agent Card"), rows: rows)
    }

    private static func baseSections(
        localID: UUID,
        conversation: Conversation?,
        isPrivate: Bool
    ) -> [SessionInfoSection] {
        var sessionRows = [row(String(localized: "Local session ID"), localID.uuidString)]
        if isPrivate {
            sessionRows.append(row(
                String(localized: "Private Chat"),
                String(localized: "Yes")
            ))
        }
        var conversationRows: [SessionInfoRow] = []
        if let conversation {
            conversationRows.append(row(
                String(localized: "Title"),
                conversation.title.isEmpty ? String(localized: "Untitled") : conversation.title
            ))
            conversationRows.append(row(
                String(localized: "Created"),
                conversation.createdAt.formatted(.iso8601)
            ))
            conversationRows.append(row(
                String(localized: "Updated"),
                conversation.updatedAt.formatted(.iso8601)
            ))
            conversationRows.append(row(
                String(localized: "Tags"),
                conversation.tags.isEmpty
                    ? String(localized: "None")
                    : list(conversation.tags.map(\.name))
            ))
            conversationRows.append(row(
                String(localized: "Pinned"),
                yesNo(conversation.isPinned)
            ))
        }
        return [
            SessionInfoSection(title: String(localized: "Session"), rows: sessionRows),
            SessionInfoSection(title: String(localized: "Conversation"), rows: conversationRows)
        ]
    }

    private static func targetSection(
        targetName: String?,
        storedModelID: String,
        serverID: String?
    ) -> SessionInfoSection {
        var rows: [SessionInfoRow] = []
        if let targetName, !targetName.isEmpty {
            rows.append(row(String(localized: "Target"), targetName))
        }
        if !storedModelID.isEmpty {
            rows.append(row(String(localized: "Stored model ID"), storedModelID))
        }
        if let serverID, !serverID.isEmpty {
            rows.append(row(String(localized: "Server ID"), serverID))
        }
        return SessionInfoSection(title: String(localized: "Target"), rows: rows)
    }

    private static func effectiveModelSection(_ model: LLMModel) -> SessionInfoSection {
        var rows = [
            row(
                String(localized: "Provider"),
                model.providerName.isEmpty ? model.provider.label : model.providerName
            ),
            row(String(localized: "Type"), modeName(model.mode))
        ]
        if !model.ownedBy.isEmpty {
            rows.append(row(String(localized: "Owner"), model.ownedBy))
        }
        let capabilities = model.capabilities.map(\.label).sorted {
            $0.localizedCompare($1) == .orderedAscending
        }
        rows.append(row(
            String(localized: "Capabilities"),
            capabilities.isEmpty ? String(localized: "None") : list(capabilities)
        ))
        if let maxInputTokens = model.maxInputTokens {
            rows.append(row(String(localized: "Input tokens"), maxInputTokens.formatted()))
        }
        if let maxOutputTokens = model.maxOutputTokens {
            rows.append(row(String(localized: "Output tokens"), maxOutputTokens.formatted()))
        }
        return SessionInfoSection(title: String(localized: "Effective Model"), rows: rows)
    }

    private static func parametersSection(_ parameters: ModelParameters) -> SessionInfoSection {
        SessionInfoSection(
            title: String(localized: "Model Parameters"),
            rows: [
                row(String(localized: "Temperature"), parameter(parameters.temperature)),
                row(String(localized: "Max tokens"), parameter(parameters.maxTokens)),
                row(String(localized: "Top P"), parameter(parameters.topP))
            ]
        )
    }

    private static func contextSection(
        conversation: Conversation?,
        contextWindowTokens: Int?,
        contextUsage: ContextUsage?,
        showsTokenUsage: Bool
    ) -> SessionInfoSection {
        var rows: [SessionInfoRow] = []
        if let contextWindowTokens {
            rows.append(row(String(localized: "Context window"), contextWindowTokens.formatted()))
        }
        if let conversation {
            let hasSummary = conversation.contextSummary?
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            rows.append(row(
                String(localized: "Context summary"),
                hasSummary ? String(localized: "Yes") : String(localized: "No")
            ))
            if let cursor = conversation.contextSummaryCursorMessageId {
                rows.append(row(String(localized: "Summary cursor"), cursor.uuidString))
            }
            let compactedCount = contextUsage?.compactedMessageCount
                ?? conversation.contextPartition().compactedCount
            rows.append(row(
                String(localized: "Compacted messages"),
                compactedCount.formatted()
            ))
        }
        if showsTokenUsage, let contextUsage {
            rows.append(row(String(localized: "Estimated context"), contextUsage.formattedUsage))
            rows.append(row(
                String(localized: "Excluded messages"),
                contextUsage.excludedMessageCount.formatted()
            ))
            rows.append(row(
                String(localized: "Latest turn over budget"),
                yesNo(contextUsage.isLatestTurnOverBudget)
            ))
        }
        return SessionInfoSection(title: String(localized: "Context"), rows: rows)
    }

    private static func tokenUsageSections(
        messages: [ChatMessage],
        currentTokenUsage: TokenUsage?,
        showsTokenUsage: Bool
    ) -> [SessionInfoSection] {
        guard showsTokenUsage else { return [] }
        let usages = messages.compactMap(\.tokenUsage)
        guard let usage = currentTokenUsage ?? aggregatedUsage(usages) else { return [] }
        let title = currentTokenUsage == nil
            ? String(localized: "Token Usage")
            : String(localized: "Current Turn Usage")
        return [SessionInfoSection(
            title: title,
            rows: [
                row(String(localized: "Prompt tokens"), usage.promptTokens.formatted()),
                row(String(localized: "Completion tokens"), usage.completionTokens.formatted()),
                row(String(localized: "Total tokens"), usage.totalTokens.formatted())
            ]
        )]
    }

    private static func aggregatedUsage(_ usages: [TokenUsage]) -> TokenUsage? {
        guard !usages.isEmpty else { return nil }
        return TokenUsage(
            promptTokens: usages.reduce(0) { $0 + $1.promptTokens },
            completionTokens: usages.reduce(0) { $0 + $1.completionTokens },
            totalTokens: usages.reduce(0) { $0 + $1.totalTokens }
        )
    }

    private static func agentSection(
        agent: A2AAgentSummary,
        record: A2AAgentRecord?,
        contextID: String?,
        taskID: String?
    ) -> SessionInfoSection {
        var rows = [row(String(localized: "Agent ID"), record?.id ?? agent.id)]
        if let contextID, !contextID.isEmpty {
            rows.append(row(String(localized: "Context ID"), contextID))
        }
        if let taskID, !taskID.isEmpty {
            rows.append(row(String(localized: "Task ID"), taskID))
        }
        if let record {
            rows.append(row(String(localized: "Card"), record.cardURL))
            rows.append(row(String(localized: "Endpoint"), record.endpointURL))
            if !record.tenant.isEmpty {
                rows.append(row(String(localized: "Tenant"), record.tenant))
            }
            rows.append(row(
                String(localized: "Streaming"),
                record.supportsStreaming ? String(localized: "Yes") : String(localized: "No")
            ))
            let savedDescription = record.description.isEmpty ? agent.description ?? "" : record.description
            if !savedDescription.isEmpty {
                rows.append(row(String(localized: "Description"), savedDescription))
            }
            for (index, skill) in record.skills.prefix(maximumListItems).enumerated() {
                rows.append(row(
                    String(localized: "Saved skill \(index + 1)"),
                    skillText(name: skill.name, description: skill.description, tags: skill.tags)
                ))
            }
        }
        if let modelName = agent.modelName, !modelName.isEmpty {
            rows.append(row(String(localized: "Configured model"), modelName))
        }
        return SessionInfoSection(title: String(localized: "Agent"), rows: rows)
    }

    private static func capabilitiesText(_ capabilities: A2AAgentCapabilities) -> String {
        var names: [String] = []
        if capabilities.streaming { names.append(String(localized: "Streaming")) }
        if capabilities.pushNotifications { names.append(String(localized: "Push notifications")) }
        if capabilities.extendedAgentCard { names.append(String(localized: "Extended card")) }
        if !capabilities.extensions.isEmpty {
            names.append(String(localized: "\(capabilities.extensions.count) extensions"))
        }
        return names.isEmpty ? String(localized: "None") : names.joined(separator: ", ")
    }

    private static func skillText(name: String, description: String, tags: [String]) -> String {
        var lines = [name]
        if !description.isEmpty { lines.append(description) }
        if !tags.isEmpty { lines.append(tags.prefix(maximumListItems).joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    private static func modeName(_ mode: LLMModel.Mode) -> String {
        switch mode {
        case .chat: String(localized: "Chat")
        case .completion: String(localized: "Completion")
        case .embedding: String(localized: "Embedding")
        case .imageGeneration: String(localized: "Image generation")
        case .audioTranscription: String(localized: "Audio transcription")
        case .audioSpeech: String(localized: "Audio speech")
        case .realtime: String(localized: "Realtime")
        case .unknown: String(localized: "Unknown")
        }
    }

    private static func parameter(_ value: Double?) -> String {
        value.map { $0.formatted() } ?? String(localized: "Default")
    }

    private static func parameter(_ value: Int?) -> String {
        value.map { $0.formatted() } ?? String(localized: "Default")
    }

    private static func list(_ values: [String]) -> String {
        values.prefix(maximumListItems).joined(separator: ", ")
    }

    private static func yesNo(_ value: Bool) -> String {
        value ? String(localized: "Yes") : String(localized: "No")
    }

    private static func row(_ label: String, _ value: String, url: URL? = nil) -> SessionInfoRow {
        SessionInfoRow(label: label, value: bounded(value), url: url)
    }

    private static func bounded(_ value: String) -> String {
        guard value.count > maximumTextLength else { return value }
        return String(value.prefix(maximumTextLength - 3)) + "..."
    }
}
