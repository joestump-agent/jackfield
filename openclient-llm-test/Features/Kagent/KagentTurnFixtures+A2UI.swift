//
//  KagentTurnFixtures+A2UI.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import Foundation
import SwiftProtobuf
@testable import openclient_llm

nonisolated extension KagentTurnFixtures {
    /// The Basic Catalog's v1.0 id, as the A2UI extension publishes it.
    static let basicCatalogID = "https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json"

    /// A `createSurface` message as the A2UI A2A extension's example writes it.
    static func createSurface(_ surfaceID: String) -> String {
        """
        {"version": "1.0", "createSurface": {"surfaceId": "\(surfaceID)", "catalogId": "\(basicCatalogID)"}}
        """
    }

    /// An `updateComponents` message for that surface, as the same example writes it.
    static func updateComponents(_ surfaceID: String, text: String = "Hello!") -> String {
        """
        {"version": "1.0", "updateComponents": {"surfaceId": "\(surfaceID)", "components": [
            {"id": "root", "component": "Text", "text": "\(text)"}
        ]}}
        """
    }

    /// An A2UI message as the mapper carries it: the JSON the part's `data` list holds, which
    /// protobuf writes back compact. Text the parser cannot read is carried as it is.
    static func a2uiJSON(_ message: String) -> Data {
        let parts = [message]
        let part = a2uiPart(parts)
        return KagentTurnEventMapper.a2uiBatches(in: artifact([part], id: "a"))[0].messages[0]
    }

    /// A data part as an agent returns A2UI messages: the extension's MIME type in the part's
    /// metadata, and the messages as a list in `data`.
    static func a2uiPart(_ messages: [String]) -> Lf_A2a_V1_Part {
        dataPart(KagentTransportFixtures.array(messages.map(jsonValue)), mimeType: KagentTurnEventMapper.a2uiMIMEType)
    }

    /// A data part with any other content, as an agent sends raw data.
    static func dataPart(_ data: Google_Protobuf_Value, mimeType: String? = nil) -> Lf_A2a_V1_Part {
        var part = Lf_A2a_V1_Part()
        part.data = data
        if let mimeType {
            part.metadata = KagentTurnFixtures.metadata(["mimeType": KagentTransportFixtures.text(mimeType)])
        }
        return part
    }
}
