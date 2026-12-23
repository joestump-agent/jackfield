//
//  KagentChatViewModel+Sessions.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Session naming and failure reading live on the engine: `sessionName(for:)` and
/// `invalidatesSession(_:)` are on the `A2ATurnEngine+History` extension. `KagentChatViewModel`
/// names the engine via typealias.
extension KagentChatViewModel {}