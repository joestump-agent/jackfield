//
//  A2ACredentialProvenanceState.swift
//  openclient-llm
//
//  Created by Joe Stump on 12/23/26.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

nonisolated struct A2ACredentialProvenanceState: Codable, Equatable, Sendable {
    var provenance: [A2ACredentialKeyProvenance] = []
    var retired: [String: [String]] = [:]

    init(
        provenance: [A2ACredentialKeyProvenance] = [],
        retired: [String: [String]] = [:]
    ) {
        self.provenance = provenance
        self.retired = retired
    }

    var credentialItems: [A2ACredentialKeyProvenance] { provenance }
}
