//
//  ConversationListView+macOS.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 12/04/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// The chats dragged out of the history, to be dropped on a project or Unfiled.
nonisolated struct ChatFolderDrag: Codable, Transferable {
    let ids: [UUID]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "wtf.stump.jackfield.chat-folder-drag",
                                                   conformingTo: .data))
            .visibility(.ownProcess)
    }
}
#endif
