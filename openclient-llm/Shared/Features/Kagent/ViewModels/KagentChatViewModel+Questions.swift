//
//  KagentChatViewModel+Questions.swift
//  openclient-llm
//
//  Created by Joe Stump on 15/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The questions an agent asks with its `ask_user` tool live on the engine: `QuestionEvent` and
/// `send(_: QuestionEvent)` are on the `A2ATurnEngine+Input` extension, and `currentQuestion`,
/// `questionProgress`, `askUserToolName`, `ask`, `resetQuestion`, `stopWaitingForAnswer` and
/// `record` are on the `A2ATurnEngine+Transcript` extension. `KagentChatViewModel` names the
/// engine via typealias.
extension KagentChatViewModel {}