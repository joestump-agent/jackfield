//
//  A2UIActionTransport.swift
//  openclient-llm
//
//  Created by Joe Stump on 19/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import A2UICore
import Foundation

/// Delivers renderer-to-agent envelopes — user actions and function responses — back to the
/// agent. The A2A path and the model chat path each supply their own transport.
nonisolated protocol A2UIActionTransport: Sendable {
    /// Sends one renderer-to-agent envelope to the agent.
    func send(_ message: RendererToAgentMessage) async throws
}

/// Raised when an envelope is delivered without a transport configured.
nonisolated enum A2UIActionTransportError: LocalizedError {
    case unconfigured

    var errorDescription: String? {
        switch self {
        case .unconfigured:
            return String(localized: "No A2UI action transport is configured.")
        }
    }
}
