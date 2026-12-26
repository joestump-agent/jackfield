//
//  KagentChatViewModel+History.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// The history members live on the engine itself: `HistoryState` is nested on `A2ATurnEngine`,
// and `hasHistory`, `newestFirst`, `loadHistory`, `sessions(from:agentID:)`, `sessionName`,
// `invalidatesSession`, `sessionRefusesMessages` and `sessionLifecycleNotice` are on the
// `A2ATurnEngine+History` extension, which this file's `KagentChatViewModel` names via typealias.
extension KagentChatViewModel {}