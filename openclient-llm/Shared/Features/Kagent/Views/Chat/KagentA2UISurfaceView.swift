//
//  KagentA2UISurfaceView.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import A2UICore
import A2UISwiftUI
import SwiftUI

/// The surfaces one A2UI batch of a kagent transcript created, rendered from the chat's surface
/// store. The store holds what every batch so far made of a surface, so the row keeps up with
/// the batches that change it later without a row of their own. A surface the store does not
/// hold, because its messages failed to apply, is left out.
struct KagentA2UISurfaceView: View {
    // MARK: - Properties

    let batch: KagentA2UIBatch
    let store: A2UISurfaceStore

    // MARK: - View

    var body: some View {
        VStack(alignment: .leading, spacing: ChatTranscriptLayout.messageSpacing) {
            ForEach(batch.surfaceIDs, id: \.self) { surfaceID in
                if let surface = store.surface(id: surfaceID) {
                    Surface(
                        viewModel: surface,
                        catalogs: JackfieldCatalog.processorCatalogs,
                        defaultCatalogID: surface.defaultCatalogID ?? JackfieldCatalog.catalogID
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.leading, ChatTranscriptLayout.avatarInset)
    }
}

// MARK: - Previews

private enum KagentA2UISurfacePreview {
    /// A store holding the surface the preview's batch created.
    @MainActor
    static func store() -> A2UISurfaceStore {
        let store = A2UISurfaceStore()
        let catalogID = JackfieldCatalog.catalogID
        let messages = [
            """
            {"version": "1.0", "createSurface": {"surfaceId": "preview", "catalogId": "\(catalogID)"}}
            """,
            """
            {"version": "1.0", "updateComponents": {"surfaceId": "preview", "components": [
                {"id": "root", "component": "Column", "children": ["title", "body"]},
                {"id": "title", "component": "Text", "text": "## Deploy finished"},
                {"id": "body", "component": "Text", "text": "jackfield 1.4 (42) is on TestFlight."}
            ]}}
            """
        ]
        store.apply(batch: messages.map { Data($0.utf8) })
        return store
    }

    static var batch: KagentA2UIBatch {
        KagentA2UIBatch(id: "artifact-1/a2ui/1", messages: [], surfaceIDs: ["preview"])
    }
}

#Preview("Compact (iPhone)") {
    KagentA2UISurfacePreview.row
        .padding()
        .frame(width: 402, height: 874)
}

#Preview("Regular (Mac)") {
    KagentA2UISurfacePreview.row
        .padding()
        .frame(width: 1000, height: 700)
}

#Preview("Regular (Mac, Dark)") {
    KagentA2UISurfacePreview.row
        .padding()
        .frame(width: 1000, height: 700)
        .environment(\.colorScheme, .dark)
}

private extension KagentA2UISurfacePreview {
    /// A transcript row with the surface, as a later batch of the turn left it.
    @MainActor
    static var row: some View {
        let store = store()
        store.apply(batch: [Data(
            """
            {"version": "1.0", "updateComponents": {"surfaceId": "preview", "components": [
                {"id": "body", "component": "Text", "text": "jackfield 1.4 (43) is on TestFlight."}
            ]}}
            """.utf8
        )])
        return KagentA2UISurfaceView(batch: batch, store: store)
    }
}
