//
//  KagentChatViewModel+Send.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// Send-refusal recovery lives on the engine: `maximumSendRetryWindow`, `sendRetryBaseDelay`,
/// `maximumSendRetryDelay`, `PendingSend` and `SendRefusalOutcome` are nested on `A2ATurnEngine`,
/// and `settleSendRefusal`, `handleSendRefusal`, `awaitSendRetry`, `clearTurn`, `retrySend` and
/// `giveUpSend` are on the `A2ATurnEngine+Send` extension. `KagentChatViewModel` names the engine
/// via typealias.
extension KagentChatViewModel {}