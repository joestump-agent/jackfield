//
//  KagentTurnEventMapper+A2UI.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import SwiftProtobuf

/// The A2UI v1.0 A2A extension as far as the wire speaks it: the capabilities a renderer
/// advertises on the messages it sends, and the data parts an agent returns its A2UI messages
/// in. The messages themselves are carried as JSON for the surface store to decode: nothing here
/// reads a component, a binding, or an action.
nonisolated extension KagentTurnEventMapper {
    /// The URI of the A2UI A2A extension, which names protocol version 1.0.
    nonisolated static let a2uiExtensionURI = "https://a2ui.org/a2a-extension/a2ui/v1.0"

    /// The message metadata key the renderer's capabilities ride on.
    nonisolated static let a2uiRendererCapabilitiesKey = "a2uiRendererCapabilities"

    /// The A2UI protocol version the capabilities are keyed by.
    nonisolated static let a2uiVersion = "1.0"

    /// The `metadata["mimeType"]` of a data part that holds A2UI messages.
    nonisolated static let a2uiMIMEType = "application/a2ui+json"

    /// The most A2UI messages one data part may hold; the rest are dropped.
    nonisolated static let maximumA2UIMessages = 256

    /// The most bytes of JSON one A2UI message may hold; a longer one is dropped.
    nonisolated static let maximumA2UIMessageBytes = 1_048_576

    /// The names of the messages that make and remove a surface.
    nonisolated static let createSurfaceKey = "createSurface"
    nonisolated static let deleteSurfaceKey = "deleteSurface"

    // MARK: - Renderer to agent

    /// The `message.metadata` that advertises what this renderer supports, keyed by protocol
    /// version: `{"1.0": {"supportedCatalogIds": [...]}}`. An agent that reads no such entry
    /// for its version offers the turn no A2UI.
    static func a2uiRendererMetadata(catalogIDs: [String]) -> Google_Protobuf_Struct {
        var catalogs = Google_Protobuf_Struct()
        catalogs.fields["supportedCatalogIds"] = Google_Protobuf_Value(
            listValue: Google_Protobuf_ListValue(values: catalogIDs.map { Google_Protobuf_Value(stringValue: $0) })
        )
        var version = Google_Protobuf_Struct()
        version.fields[a2uiVersion] = Google_Protobuf_Value(structValue: catalogs)
        var metadata = Google_Protobuf_Struct()
        metadata.fields[a2uiRendererCapabilitiesKey] = Google_Protobuf_Value(structValue: version)
        return metadata
    }

    // MARK: - Agent to renderer

    /// Whether a part is one the A2UI extension defines: a data part whose metadata names the
    /// A2UI MIME type.
    static func isA2UI(_ part: Lf_A2a_V1_Part) -> Bool {
        if case .stringValue(let mimeType)? = part.metadata.fields["mimeType"]?.kind {
            return mimeType == a2uiMIMEType
        }
        return false
    }

    /// The A2UI batches among an artifact's parts, in part order. A part whose `data` is not a
    /// list of messages, a message that is not an object or is too large, and the messages past
    /// the bound are left out; the rest of the part still applies, as the extension requires.
    static func a2uiBatches(in artifact: Lf_A2a_V1_Artifact) -> [KagentA2UIBatch] {
        artifact.parts.enumerated().compactMap { index, part in
            guard isA2UI(part) else { return nil }
            let messages = a2uiMessages(in: part)
            guard !messages.isEmpty else { return nil }
            return KagentA2UIBatch(
                id: "\(artifact.artifactID)/a2ui/\(index)",
                messages: messages,
                surfaceIDs: messages.compactMap { surfaceID(in: $0, named: createSurfaceKey) },
                deletedSurfaceIDs: messages.compactMap { surfaceID(in: $0, named: deleteSurfaceKey) }
            )
        }
    }

    private static func a2uiMessages(in part: Lf_A2a_V1_Part) -> [Data] {
        guard case .data(let value)? = part.content, case .listValue(let list)? = value.kind else { return [] }
        return list.values.prefix(maximumA2UIMessages).compactMap { message in
            guard case .structValue = message.kind,
                  let data = canonicalJSON(message).map({ Data($0.utf8) }),
                  data.count <= maximumA2UIMessageBytes else { return nil }
            return data
        }
    }

    /// A message as compact JSON with its object keys sorted, so that the same message is the
    /// same bytes however protobuf orders the fields of a struct it holds. Scalars are written
    /// as protobuf writes them.
    private static func canonicalJSON(_ value: Google_Protobuf_Value) -> String? {
        switch value.kind {
        case .structValue(let object):
            let fields = try? object.fields.keys.sorted().map { key in
                guard let inner = canonicalJSON(object.fields[key] ?? Google_Protobuf_Value()),
                      let name = try? Google_Protobuf_Value(stringValue: key).jsonString() else {
                    throw CanonicalError.unwritable
                }
                return name + ":" + inner
            }
            guard let fields else { return nil }
            return "{" + fields.joined(separator: ",") + "}"
        case .listValue(let list):
            let items = try? list.values.map { value -> String in
                guard let item = canonicalJSON(value) else { throw CanonicalError.unwritable }
                return item
            }
            guard let items else { return nil }
            return "[" + items.joined(separator: ",") + "]"
        case .nullValue:
            return "null"
        case .stringValue, .numberValue, .boolValue:
            return try? value.jsonString()
        case .none:
            return nil
        }
    }

    private enum CanonicalError: Error {
        case unwritable
    }

    /// The surface a message makes or removes, when it is the message `key` names and says one.
    private static func surfaceID(in message: Data, named key: String) -> String? {
        guard let message = try? Google_Protobuf_Value(jsonUTF8Data: message),
              case .structValue(let object)? = message.kind,
              case .structValue(let changed)? = object.fields[key]?.kind,
              case .stringValue(let id)? = changed.fields["surfaceId"]?.kind, !id.isEmpty else {
            return nil
        }
        return id
    }
}
