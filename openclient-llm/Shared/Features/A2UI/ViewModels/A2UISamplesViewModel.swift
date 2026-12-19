//
//  A2UISamplesViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import A2UISwiftUI
import BasicCatalogSwiftUI
import Foundation

/// Loads the bundled A2UI sample stream, folds its messages into a surface with the official
/// Swift SDK, and exposes the resulting surface state for rendering.
@Observable
@MainActor
final class A2UISamplesViewModel {
    // MARK: - Properties

    enum Event {
        case viewAppeared
    }

    enum State {
        case loading
        case loaded(LoadedState)
        case failed(String)
    }

    struct LoadedState {
        var sampleName: String
        var sampleDescription: String
        var processedMessageCount: Int
        var surfaceViewModel: SurfaceViewModel?
    }

    private(set) var state: State

    /// SwiftUI component catalogs for every supported A2UI protocol version.
    let catalogs: [Catalog<ComponentImplementation>]

    @ObservationIgnored private let processor: MessageProcessor
    @ObservationIgnored private let parser = MessageParser()

    // MARK: - Init

    init() {
        let catalogs = BasicCatalogImplementation.allCatalogs
        self.catalogs = catalogs
        self.processor = MessageProcessor(catalogs: catalogs)
        self.state = .loading
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            loadSample()
        }
    }

    // MARK: - Private

    private func loadSample() {
        guard case .loading = state else { return }
        do {
            let sample = try loadBundledSample()
            for message in sample.messages {
                processor.process(message: message)
            }
            state = .loaded(
                LoadedState(
                    sampleName: sample.name,
                    sampleDescription: sample.description,
                    processedMessageCount: sample.messages.count,
                    surfaceViewModel: processor.surfaceGroupModel.surfacesMap.values.first
                )
            )
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func loadBundledSample() throws -> Sample {
        guard let url = Self.sampleResourceURL() else {
            throw SampleLoadError.resourceMissing
        }
        let data = try Data(contentsOf: url)
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let name = root["name"] as? String,
            let description = root["description"] as? String,
            let rawMessages = root["messages"] as? [[String: Any]]
        else {
            throw SampleLoadError.malformedFile
        }
        var messages: [AgentToRendererMessage] = []
        messages.reserveCapacity(rawMessages.count)
        for rawMessage in rawMessages {
            let messageData = try JSONSerialization.data(withJSONObject: rawMessage)
            messages.append(try parser.decode(jsonData: messageData))
        }
        return Sample(name: name, description: description, messages: messages)
    }

    /// The synchronized group may bundle the resource at the bundle root or inside its folder.
    private static func sampleResourceURL() -> URL? {
        if let url = Bundle.main.url(
            forResource: "scaffold-simple-text",
            withExtension: "json",
            subdirectory: "A2UI"
        ) {
            return url
        }
        return Bundle.main.url(forResource: "scaffold-simple-text", withExtension: "json")
    }

    private struct Sample {
        var name: String
        var description: String
        var messages: [AgentToRendererMessage]
    }

    private enum SampleLoadError: LocalizedError {
        case resourceMissing
        case malformedFile

        var errorDescription: String? {
            switch self {
            case .resourceMissing:
                return String(localized: "The bundled A2UI sample file is missing from the app.")
            case .malformedFile:
                return String(
                    localized: "The bundled A2UI sample file is not in the expected format."
                )
            }
        }
    }
}
