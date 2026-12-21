//
//  A2AWireMapping.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - Wire to feature models

nonisolated extension A2AMessage {
    /// The feature model of a wire message. Fields the server left out read as empty.
    init(wire: A2AWire.Message) {
        self.init(
            messageID: wire.messageId,
            contextID: wire.contextId ?? "",
            taskID: wire.taskId ?? "",
            role: A2ARole(wireName: wire.role),
            parts: wire.parts.compactMap(A2APart.init(wire:)),
            metadata: wire.metadata ?? [:],
            extensions: wire.extensions ?? [],
            referenceTaskIDs: wire.referenceTaskIds ?? []
        )
    }
}

nonisolated extension A2APart {
    /// The feature model of a wire part, by which of its content fields is set. A file whose
    /// bytes are not base64, and a part with no content at all, are dropped rather than shown
    /// as something they are not.
    init?(wire: A2AWire.Part) {
        let metadata = wire.metadata ?? [:]
        let mediaType = wire.mediaType ?? ""
        if let text = wire.text {
            self = .text(A2ATextPart(text: text, mediaType: mediaType, metadata: metadata))
        } else if let url = wire.url {
            self = .file(
                A2AFilePart(content: .url(url), filename: wire.filename ?? "", mediaType: mediaType, metadata: metadata)
            )
        } else if let raw = wire.raw {
            guard let bytes = Data(base64Encoded: raw) else { return nil }
            let part = A2AFilePart(
                content: .bytes(bytes), filename: wire.filename ?? "", mediaType: mediaType, metadata: metadata
            )
            self = .file(part)
        } else if let data = wire.data {
            self = .data(A2ADataPart(data: data, mediaType: mediaType, metadata: metadata))
        } else {
            return nil
        }
    }
}

nonisolated extension A2AArtifact {
    init(wire: A2AWire.Artifact) {
        self.init(
            artifactID: wire.artifactId,
            name: wire.name ?? "",
            description: wire.description ?? "",
            parts: wire.parts.compactMap(A2APart.init(wire:)),
            metadata: wire.metadata ?? [:],
            extensions: wire.extensions ?? []
        )
    }
}

nonisolated extension A2ATaskStatus {
    init(wire: A2AWire.TaskStatus) {
        self.init(
            state: A2ATaskState(wireName: wire.state),
            message: wire.message.map(A2AMessage.init(wire:)),
            timestamp: wire.timestamp.flatMap(A2ATimestamp.date(from:))
        )
    }
}

nonisolated extension A2ATask {
    init(wire: A2AWire.Task) {
        self.init(
            id: wire.id,
            contextID: wire.contextId ?? "",
            status: A2ATaskStatus(wire: wire.status),
            artifacts: (wire.artifacts ?? []).map(A2AArtifact.init(wire:)),
            history: (wire.history ?? []).map(A2AMessage.init(wire:)),
            metadata: wire.metadata ?? [:]
        )
    }
}

nonisolated extension A2AArtifactUpdate {
    init(wire: A2AWire.ArtifactUpdate) {
        self.init(
            taskID: wire.taskId,
            contextID: wire.contextId ?? "",
            artifact: A2AArtifact(wire: wire.artifact),
            appends: wire.append ?? false,
            isLastChunk: wire.lastChunk ?? false,
            metadata: wire.metadata ?? [:]
        )
    }
}

// MARK: - Feature models to wire

nonisolated extension A2AWire.Part {
    init(_ part: A2APart) {
        var wire = A2AWire.Part(
            text: nil, raw: nil, url: nil, data: nil, metadata: nil, filename: nil, mediaType: nil
        )
        switch part {
        case .text(let text):
            wire.text = text.text
            wire.mediaType = text.mediaType
            wire.metadata = text.metadata.isEmpty ? nil : text.metadata
        case .file(let file):
            switch file.content {
            case .bytes(let bytes): wire.raw = bytes.base64EncodedString()
            case .url(let url): wire.url = url
            }
            wire.mediaType = file.mediaType
            wire.filename = file.filename.isEmpty ? nil : file.filename
            wire.metadata = file.metadata.isEmpty ? nil : file.metadata
        case .data(let data):
            wire.data = data.data
            wire.mediaType = data.mediaType
            wire.metadata = data.metadata.isEmpty ? nil : data.metadata
        }
        self = wire
    }
}

nonisolated extension A2AWire.Message {
    init(_ message: A2AMessage) {
        self.init(
            messageId: message.messageID,
            contextId: message.contextID.isEmpty ? nil : message.contextID,
            taskId: message.taskID.isEmpty ? nil : message.taskID,
            role: message.role.wireName,
            parts: message.parts.map(A2AWire.Part.init),
            metadata: message.metadata.isEmpty ? nil : message.metadata,
            extensions: message.extensions.isEmpty ? nil : message.extensions,
            referenceTaskIds: message.referenceTaskIDs.isEmpty ? nil : message.referenceTaskIDs
        )
    }
}

nonisolated extension A2AWire.SendParameters {
    init(_ request: A2ASendRequest, tenant: String?) {
        self.init(
            tenant: tenant,
            message: A2AWire.Message(request.message),
            configuration: A2AWire.SendConfiguration(
                acceptedOutputModes: request.configuration.acceptedOutputModes.isEmpty
                    ? nil : request.configuration.acceptedOutputModes,
                returnImmediately: request.configuration.returnImmediately ? true : nil
            ),
            metadata: request.metadata.isEmpty ? nil : request.metadata
        )
    }
}

nonisolated extension A2AWire.ListTasksParameters {
    init(_ query: A2ATaskQuery, tenant: String?, pageToken: String) {
        self.init(
            tenant: tenant,
            contextId: query.contextID.isEmpty ? nil : query.contextID,
            status: query.status?.wireName,
            pageSize: query.pageSize,
            pageToken: pageToken.isEmpty ? nil : pageToken,
            historyLength: query.historyLength,
            statusTimestampAfter: query.statusTimestampAfter.map(A2ATimestamp.wireString(from:)),
            // The server reads a missing field as false, so true is sent explicitly; omitting it
            // would strip the artifacts that carry an agent's whole reply.
            includeArtifacts: query.includeArtifacts
        )
    }
}
