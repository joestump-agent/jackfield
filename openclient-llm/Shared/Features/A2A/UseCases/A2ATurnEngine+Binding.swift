//
//  A2ATurnEngine+Binding.swift
//  openclient-llm
//
//  Created by Joe Stump on 21/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - Binding resolution

extension A2ATurnEngine {
    func openA2AContext(_ contextID: String) {
        self.agentContextID = contextID
        open(A2AContextSummary(
            id: contextID, agentID: agentID, name: mirroredConversation?.title ?? "",
            state: .ready, updatedAt: mirroredConversation?.updatedAt, failureMessage: nil
        ), keepingConversation: true)
    }

    /// Connects the chat to its local conversation and the conversation to its session: a chat
    /// opened with a session adopts the conversation bound to that session, and a chat opened
    /// from recents adopts the session its conversation is bound to. Runs when the chat appears,
    /// and again when the user comes back while a bound session could not be read. A binding the
    /// server or the device does not hold simply leaves the chat as it was.
    func resolveBindingSession() {
        resolveSessionTask?.cancel()
        let conversationRepository = conversationRepository
        let knownSessionID = session?.id
        let knownConversationID = session == nil ? conversationID : nil
        if session == nil, mirroredConversation != nil { awaitsBoundSession = true }
        isResolvingBoundSession = true
        resolveSessionTask = Task { [weak self] in
            guard let self else { return }
            defer {
                // A lookup another one replaced leaves the flag to the one that replaced it.
                if !Task.isCancelled { self.isResolvingBoundSession = false }
            }
            do {
                let bindings = try await conversationRepository.loadAgentBindings()
                guard !Task.isCancelled else { return }
                if let knownSessionID, self.mirroredConversation == nil,
                   let binding = bindings.first(where: { $0.sessionID == knownSessionID }) {
                    let conversations = try await conversationRepository.loadLocal()
                    guard !Task.isCancelled, self.mirroredConversation == nil,
                          let conversation = conversations.first(where: { $0.id == binding.conversationId }) else {
                        return
                    }
                    self.mirroredConversation = conversation
                    self.conversationID = conversation.id
                    self.onTargetChanged?()
                    return
                }
                guard knownSessionID == nil else { return }
                let binding = bindings.first { $0.conversationId == knownConversationID }
                let boundContextID = binding?.contextID ?? binding?.sessionID
                guard let sessionID = boundContextID else {
                    // Nothing binds this conversation to a context: the server names one for the
                    // first message, under this conversation.
                    self.awaitsBoundSession = false
                    return
                }
                // A context needs no lookup: the chat opens on it and its transcript says
                // whether the server still holds anything of it.
                guard !Task.isCancelled, self.session == nil else { return }
                self.openA2AContext(sessionID)
            } catch {
                // A chat with no binding to resolve is the normal state of a new chat. One whose
                // bindings cannot be read stays unable to send, and asks again when the user
                // comes back.
            }
        }
    }
}
