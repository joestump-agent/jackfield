//
//  SeededLibraryContent.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/30/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

#if DEBUG || SEEDED_LIBRARY

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What the seeded library holds. Every id, date, text, and picture derives from its position, so
/// two devices measure the same data.
nonisolated struct SeededLibraryContent: Sendable {
    // MARK: - Supporting Types

    enum WriteError: Error {
        case photoEncodingFailed
    }

    // MARK: - Properties

    /// Raise it when the content changes, so devices write the new library instead of keeping the old one.
    static let version = 1
    static let modelID = "seeded-model"
    /// `UserProfileManager.fileName`, which only the main actor can read.
    static let profileFileName = "UserProfile.json"

    var chatCount = 300
    var longChatMessageCount = 500
    var toolRoundCount = 50
    var photoCount = 6
    /// 12 megapixels.
    var photoWidth = 4_032
    var photoHeight = 3_024
    var mcpServerCount = 8
    var mcpToolCount = 200

    // MARK: - Public

    func write(to directory: URL) throws {
        let conversationsURL = directory.appending(path: "Conversations", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: conversationsURL, withIntermediateDirectories: true)
        let encoder = SyncJSONCoding.makeEncoder()
        for conversation in conversations() {
            let data = try encoder.encode(conversation)
            try data.write(to: conversationsURL.appending(path: "\(conversation.id.uuidString).json"))
        }
        // An existing profile also keeps the profile store from importing one out of iCloud.
        let profile = UserProfile(name: "Seeded User", modifiedAt: Self.referenceDate)
        try encoder.encode(profile).write(to: directory.appending(path: Self.profileFileName))
        try writePhotos(to: directory)
    }

    /// The special chats come first in the history, then the ordinary ones by age.
    func conversations() -> [Conversation] {
        let special = [longChat(), toolChat(), photoChat()]
        return special + (special.count..<chatCount).map(ordinaryChat)
    }

    func mcpDiscovery() -> MCPDiscoveryResult {
        let servers = (0..<mcpServerCount).map { index in
            MCPServerInfo(
                serverId: "seeded-server-\(index)", serverName: "seeded_server_\(index)",
                description: "Made-up tools for performance measurements.", allowedTools: nil
            )
        }
        return MCPDiscoveryResult(servers: servers, tools: mcpTools(servers: servers))
    }
}

// MARK: - Chats

private nonisolated extension SeededLibraryContent {
    /// 1 January 2026, 00:00 UTC.
    static var referenceDate: Date { Date(timeIntervalSince1970: 1_767_225_600) }

    static let sentences = [
        "The first reading looked fine, so the second one came as a surprise.",
        "Most of the time goes to waiting, not to work.",
        "A smaller change is easier to check and easier to take back.",
        "Keep the list short enough to read on a phone.",
        "The older version stored the same value in two places.",
        "Nobody noticed until the library grew past a hundred items.",
        "Write down what you measured before you change anything.",
        "The cache answers quickly, but only when the key is stable."
    ]

    func longChat() -> Conversation {
        chat(0, title: "Seeded: \(longChatMessageCount) messages", messages: (0..<longChatMessageCount).map {
            message(chat: 0, $0)
        })
    }

    func toolChat() -> Conversation {
        var messages = [message(chat: 1, 0)]
        for round in 0..<toolRoundCount {
            let call = ToolCall(
                id: "seeded-call-\(round)", type: "function",
                function: ToolCallFunction(name: "web_search", arguments: "{\"query\":\"seeded query \(round)\"}")
            )
            messages.append(ChatMessage(
                id: Self.id(chat: 1, messages.count), role: .assistant, content: "",
                timestamp: date(chat: 1, messages.count), toolCalls: [call]
            ))
            messages.append(ChatMessage(
                id: Self.id(chat: 1, messages.count), role: .tool, content: text(seed: round, sentences: 20),
                timestamp: date(chat: 1, messages.count), toolCallId: call.id, toolName: call.function.name
            ))
        }
        messages.append(ChatMessage(
            id: Self.id(chat: 1, messages.count), role: .assistant, content: markdown(seed: 1),
            timestamp: date(chat: 1, messages.count)
        ))
        return chat(1, title: "Seeded: \(toolRoundCount) tool rounds", messages: messages)
    }

    func photoChat() -> Conversation {
        let question = ChatMessage(
            id: Self.id(chat: 2, 0), role: .user, content: "What do these pictures have in common?",
            timestamp: date(chat: 2, 0), attachments: (0..<photoCount).map(photoAttachment)
        )
        return chat(2, title: "Seeded: \(photoCount) photos", messages: [question, message(chat: 2, 1)])
    }

    func ordinaryChat(_ index: Int) -> Conversation {
        chat(index, title: "Seeded chat \(index)", messages: (0..<(4 + index % 8 * 2)).map {
            message(chat: index, $0)
        })
    }

    func chat(_ index: Int, title: String, messages: [ChatMessage]) -> Conversation {
        Conversation(
            id: Self.id(chat: index), title: title, modelId: Self.modelID, messages: messages,
            isPinned: index % 60 == 5,
            tags: index % 4 == 0 ? [ConversationTag(name: "seeded-\(index % 5)", color: .blue)] : [],
            createdAt: date(chat: index, 0), updatedAt: date(chat: index, messages.count)
        )
    }

    func message(chat: Int, _ index: Int) -> ChatMessage {
        ChatMessage(
            id: Self.id(chat: chat, index), role: index.isMultiple(of: 2) ? .user : .assistant,
            content: index.isMultiple(of: 2)
                ? text(seed: chat + index, sentences: 2) : markdown(seed: chat + index),
            timestamp: date(chat: chat, index)
        )
    }

    func text(seed: Int, sentences count: Int) -> String {
        (0..<count).map { Self.sentences[(seed + $0 * 3) % Self.sentences.count] }.joined(separator: " ")
    }

    func markdown(seed: Int) -> String {
        """
        ## Answer \(seed)

        \(text(seed: seed, sentences: 6))

        - **First:** \(text(seed: seed + 1, sentences: 1))
        - **Second:** \(text(seed: seed + 2, sentences: 1))

        ```swift
        let value = \(seed)
        print("Seeded value", value)
        ```

        \(text(seed: seed + 3, sentences: 4))
        """
    }

    /// Chats are six hours apart, the first the newest, and their messages a second apart.
    func date(chat: Int, _ message: Int) -> Date {
        Self.referenceDate.addingTimeInterval(TimeInterval(message - chat * 21_600))
    }

    static func id(chat: Int, _ item: Int? = nil) -> UUID {
        let chat = UInt16(chat)
        let item = UInt16(item.map { $0 + 1 } ?? 0)
        return UUID(uuid: (
            0x5E, 0xED, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0,
            UInt8(chat >> 8), UInt8(chat & 0xFF), UInt8(item >> 8), UInt8(item & 0xFF)
        ))
    }
}

// MARK: - Photos

private nonisolated extension SeededLibraryContent {
    func photoAttachment(_ index: Int) -> ChatMessage.Attachment {
        let id = Self.id(chat: 2, 1_000 + index)
        return ChatMessage.Attachment(
            id: id, type: .image, fileName: "seeded-\(index).jpg", mimeType: "image/jpeg",
            fileRelativePath: "Attachments/\(Self.id(chat: 2).uuidString)/\(id.uuidString).jpg"
        )
    }

    func writePhotos(to directory: URL) throws {
        for index in 0..<photoCount {
            let url = directory.appending(path: photoAttachment(index).fileRelativePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try autoreleasepool { try photo(index).write(to: url) }
        }
    }

    /// Overlapping rectangles in many colors, so the file is not trivially small to decode.
    func photo(_ index: Int) throws -> Data {
        guard let context = CGContext(
            data: nil, width: photoWidth, height: photoHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw WriteError.photoEncodingFailed }
        for step in 0..<4_000 {
            let seed = step * 7_919 + index * 104_729
            context.setFillColor(
                red: CGFloat(seed % 251) / 250, green: CGFloat(seed % 241) / 240,
                blue: CGFloat(seed % 239) / 238, alpha: 1
            )
            context.fill(CGRect(
                x: seed % photoWidth, y: seed / 3 % photoHeight,
                width: photoWidth / 40 + seed % 97, height: photoHeight / 40 + seed % 89
            ))
        }
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(
                data, UTType.jpeg.identifier as CFString, 1, nil
              ) else { throw WriteError.photoEncodingFailed }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { throw WriteError.photoEncodingFailed }
        return data as Data
    }
}

// MARK: - MCP Tools

private nonisolated extension SeededLibraryContent {
    func mcpTools(servers: [MCPServerInfo]) -> [MCPToolInfo] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (0..<mcpToolCount).map { index in
            let server = servers[index % servers.count]
            let schema = mcpSchema(index)
            return MCPToolInfo(
                name: "seeded_tool_\(index)", description: text(seed: index, sentences: 3),
                serverId: server.serverId, serverName: server.serverName, inputSchema: schema,
                rawInputSchemaData: try? encoder.encode(schema), isInputSchemaSupported: true
            )
        }
    }

    func mcpSchema(_ index: Int) -> MCPJSONSchema {
        func field(_ type: String, _ seed: Int) -> MCPJSONSchema {
            MCPJSONSchema(
                type: type, properties: nil, required: nil, description: text(seed: seed, sentences: 1),
                items: nil, enum: nil
            )
        }
        return MCPJSONSchema(
            type: "object",
            properties: [
                "query": field("string", index), "limit": field("integer", index + 1),
                "includeArchived": field("boolean", index + 2), "path": field("string", index + 3)
            ],
            required: ["query"], description: nil, items: nil, enum: nil
        )
    }
}

#endif
