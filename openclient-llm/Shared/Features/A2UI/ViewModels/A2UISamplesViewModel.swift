//
//  A2UISamplesViewModel.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import A2UISwiftUI
import BasicCatalog
import BasicCatalogSwiftUI
import Foundation

/// Loads a bundled A2UI sample stream, folds its messages into a surface with the official
/// Swift SDK, and exposes the resulting surface state for rendering. The sample stream can be
/// created against Jackfield's own catalog or against the Basic Catalog, which remains the
/// fallback.
@Observable
@MainActor
final class A2UISamplesViewModel {
    // MARK: - Properties

    enum Event {
        case viewAppeared
        case selectSample(Sample)
        case selectCatalog(CatalogChoice)
    }

    /// The bundled sample streams the page can render.
    enum Sample: String, CaseIterable, Identifiable {
        case simpleText
        case catalogShowcase

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .simpleText:
                return String(localized: "Simple Text")
            case .catalogShowcase:
                return String(localized: "Catalog Showcase")
            }
        }

        /// The bundled JSON resource file name, without the extension.
        var resourceName: String {
            switch self {
            case .simpleText:
                return "scaffold-simple-text"
            case .catalogShowcase:
                return "jackfield-catalog-sample"
            }
        }
    }

    /// The catalog a sample surface is created against.
    enum CatalogChoice: String, CaseIterable, Identifiable {
        case jackfield
        case basic

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .jackfield:
                return String(localized: "Jackfield")
            case .basic:
                return String(localized: "Basic Catalog")
            }
        }

        /// The v1.0 catalog id the sample surface is created with for this choice.
        var catalogID: String {
            switch self {
            case .jackfield:
                return JackfieldCatalog.catalogID
            case .basic:
                return BasicCatalog.catalogURI(version: .v10)
            }
        }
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
        var renderedCatalogID: String
    }

    private(set) var state: State

    /// The bundled sample currently streaming.
    private(set) var selectedSample: Sample

    /// The catalog the sample surface is rendered with.
    private(set) var selectedCatalog: CatalogChoice

    /// SwiftUI component catalogs for every supported A2UI protocol version: the Basic Catalog
    /// plus Jackfield's own catalog, so a surface can bind to either.
    let catalogs: [Catalog<ComponentImplementation>]

    @ObservationIgnored private var processor: MessageProcessor
    @ObservationIgnored private let parser = MessageParser()

    // MARK: - Init

    init() {
        let catalogs = JackfieldCatalog.processorCatalogs
        self.catalogs = catalogs
        self.processor = MessageProcessor(catalogs: catalogs)
        self.state = .loading
        self.selectedSample = .catalogShowcase
        self.selectedCatalog = .jackfield
    }

    // MARK: - Input functions

    func send(_ event: Event) {
        switch event {
        case .viewAppeared:
            loadSample()
        case .selectSample(let sample):
            guard sample != selectedSample else { return }
            selectedSample = sample
            loadSample()
        case .selectCatalog(let catalog):
            guard catalog != selectedCatalog else { return }
            selectedCatalog = catalog
            loadSample()
        }
    }

    // MARK: - Private

    private func loadSample() {
        // Every load starts from a fresh processor: surfaces keep the catalogs they were
        // created with, so the chosen catalog applies from the first message on.
        processor = MessageProcessor(catalogs: catalogs)
        do {
            let sample = try loadBundledSample(resourceNamed: selectedSample.resourceName)
            for message in sample.messages {
                processor.process(
                    message: Self.retargetedCreateSurface(
                        message, to: selectedCatalog.catalogID))
            }
            let surfaceViewModel = processor.surfaceGroupModel.surfacesMap.values.first
            state = .loaded(
                LoadedState(
                    sampleName: sample.name,
                    sampleDescription: sample.description,
                    processedMessageCount: sample.messages.count,
                    surfaceViewModel: surfaceViewModel,
                    renderedCatalogID:
                        surfaceViewModel?.defaultCatalogID ?? selectedCatalog.catalogID
                )
            )
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Rewrites the stream's `createSurface` message to carry `catalogID`, so the same fixture
    /// renders under either catalog.
    private static func retargetedCreateSurface(
        _ message: AgentToRendererMessage,
        to catalogID: String
    ) -> AgentToRendererMessage {
        guard case .createSurface(let create) = message else { return message }
        return .createSurface(
            CreateSurfaceMessage(
                surfaceID: create.surfaceID,
                catalogID: catalogID,
                theme: create.theme,
                shouldSendDataModel: create.shouldSendDataModel,
                components: create.components,
                dataModel: create.dataModel,
                metadata: create.metadata,
                version: create.version
            ))
    }

    private func loadBundledSample(resourceNamed name: String) throws -> SampleStream {
        guard let url = Self.sampleResourceURL(named: name) else {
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
        return SampleStream(name: name, description: description, messages: messages)
    }

    /// The synchronized group may bundle the resource at the bundle root or inside its folder.
    private static func sampleResourceURL(named name: String) -> URL? {
        if let url = Bundle.main.url(
            forResource: name,
            withExtension: "json",
            subdirectory: "A2UI"
        ) {
            return url
        }
        return Bundle.main.url(forResource: name, withExtension: "json")
    }

    private struct SampleStream {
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
