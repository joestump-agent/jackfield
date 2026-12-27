//
//  A2UISurfaceStore.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import A2UISwiftUI
import BasicCatalogSwiftUI
import Foundation
import OrderedJSON

/// Folds ordered batches of A2UI agent-to-renderer messages into surface state with the
/// official Swift SDK, and exposes the renderer side of the protocol: surfaces by id,
/// renderer-to-agent action envelopes, and renderer capabilities.
///
/// Both the A2A path and the model chat path drive their surfaces through one store, so
/// neither has to touch `MessageProcessor` or the message enums directly. Batches are
/// non-transactional, as the protocol requires: a message that fails to parse or process is
/// reported as an `A2UIBatchError` and the rest of the batch still applies.
@Observable
@MainActor
final class A2UISurfaceStore {
    // MARK: - Properties

    /// The protocol version this store pins its support to.
    static let protocolVersion: A2UIProtocolVersion = .v10

    /// The catalogs the store registers by default: the Basic Catalog for every supported
    /// protocol version, with Jackfield's own catalog alongside it.
    static let defaultCatalogs: [any CatalogProtocol] = JackfieldCatalog.processorCatalogs

    /// The active surfaces, keyed by surface id. Refreshed after every applied batch.
    private(set) var surfaces: [String: SurfaceViewModel] = [:]

    @ObservationIgnored private let processor: MessageProcessor
    @ObservationIgnored private let parser = MessageParser()
    @ObservationIgnored private let actionTransport: (any A2UIActionTransport)?
    @ObservationIgnored private var rendererErrors: [RendererError] = []

    // MARK: - Init

    /// - Parameters:
    ///   - catalogs: The catalogs surfaces may bind to. Defaults to the Basic Catalog for
    ///     every supported protocol version plus Jackfield's own catalog; a feature may
    ///     register another catalog on top.
    ///   - actionTransport: Delivers renderer-to-agent envelopes — user actions and function
    ///     responses — back to the agent. Nil until the driving path supplies one.
    init(
        catalogs: [any CatalogProtocol] = A2UISurfaceStore.defaultCatalogs,
        actionTransport: (any A2UIActionTransport)? = nil
    ) {
        self.actionTransport = actionTransport
        let processor = MessageProcessor(catalogs: catalogs)
        self.processor = processor
        processor.outboundListener = { [weak self] message in
            // Safety: MessageProcessor is @MainActor and invokes the listener synchronously
            // from main-actor code, so this closure always runs on the main actor.
            MainActor.assumeIsolated {
                self?.deliverOutbound(message)
            }
        }
    }

    // MARK: - Input functions

    /// The active surface with the given id, or nil when no surface carries it.
    func surface(id: String) -> SurfaceViewModel? {
        processor.surfaceGroupModel[id]
    }

    /// Registers another catalog that surfaces created after this call may bind to.
    func addCatalog(_ catalog: any CatalogProtocol) throws {
        try processor.addCatalog(catalog)
    }

    /// The renderer capabilities advertised for protocol version 1.0:
    /// `{"1.0": {"supportedCatalogIds": [...]}}`.
    func rendererCapabilities() throws -> JSONValue {
        try processor.getRendererCapabilities(
            options: .init(versions: [Self.protocolVersion], includeInlineCatalogs: false))
    }

    /// Builds the renderer-to-agent envelope for a user action on a surface.
    func makeActionMessage(
        name: String,
        surfaceID: String,
        sourceComponentID: String,
        context: [String: JSONValue] = [:],
        userMessage: String? = nil,
        metadata: [String: JSONValue]? = nil,
        timestamp: String = ISO8601DateFormatter().string(from: Date())
    ) -> RendererToAgentMessage {
        let version = processor.surfaceGroupModel[surfaceID]?.protocolVersion
            ?? Self.protocolVersion
        let action = RendererAction(
            name: name,
            surfaceID: surfaceID,
            sourceComponentID: sourceComponentID,
            timestamp: timestamp,
            context: context,
            userMessage: userMessage,
            metadata: metadata,
            version: version
        )
        return .action(action)
    }

    /// Sends a renderer-to-agent envelope through the store's transport.
    func send(action: RendererToAgentMessage) async throws {
        guard let actionTransport else {
            throw A2UIActionTransportError.unconfigured
        }
        try await actionTransport.send(action)
    }

    /// Applies an ordered batch of raw A2UI messages, decoding and processing each in order.
    ///
    /// Returns one `A2UIBatchError` per message that failed, in batch order; the remaining
    /// messages still apply. Corrupt payloads and unknown protocol versions surface as parse
    /// errors instead of crashing.
    @discardableResult
    func apply(batch: [Data]) -> [A2UIBatchError] {
        var errors: [A2UIBatchError] = []
        for (index, data) in batch.enumerated() {
            let errorMark = rendererErrors.count
            do {
                let message = try parser.decode(jsonData: data)
                processor.process(message: message)
                let surfaced = Array(rendererErrors[errorMark...])
                rendererErrors.removeFirst(errorMark)
                for error in surfaced {
                    errors.append(
                        A2UIBatchError(
                            messageIndex: index,
                            surfaceID: Self.surfaceID(of: error) ?? message.surfaceID,
                            reason: Self.describe(error)
                        ))
                }
            } catch {
                LogManager.error(
                    "A2UI: message \(index) failed to parse: \(error.localizedDescription)")
                errors.append(
                    A2UIBatchError(
                        messageIndex: index, surfaceID: nil, reason: error.localizedDescription))
            }
        }
        refreshSurfaces()
        return errors
    }

    // MARK: - Private

    private func deliverOutbound(_ message: RendererToAgentMessage) {
        switch message {
        case .error(let error):
            rendererErrors.append(error)
        case .action, .callAgentFunction, .rendererFunctionResponse:
            guard let actionTransport else { return }
            Task { @MainActor in
                do {
                    try await actionTransport.send(message)
                } catch {
                    LogManager.error(
                        "A2UI: outbound delivery failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func refreshSurfaces() {
        surfaces = processor.surfaceGroupModel.surfacesMap
    }

    private static func describe(_ error: RendererError) -> String {
        switch error {
        case .validationFailed(let failure):
            return failure.message
        case .generic(let generic):
            return generic.message
        }
    }

    private static func surfaceID(of error: RendererError) -> String? {
        switch error {
        case .validationFailed(let failure):
            return failure.surfaceID
        case .generic(let generic):
            return generic.surfaceID
        }
    }
}
