//
//  ConversationExportFile.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// One chat offered to the share sheet as a JSON file.
///
/// Holding one costs nothing: the document, with its attachments, is encoded and written only when
/// the destination the user picked asks for the file. A row can therefore offer it on every render.
nonisolated struct ConversationExportFile: Transferable {
    let conversation: Conversation
    /// An agent chat's session binding goes with it, as the history list last read it.
    let agentBindings: [ConversationAgentBinding]
    let title: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { file in
            SentTransferredFile(try await ConversationExportFileRepository().write(file))
        }
        .suggestedFileName { $0.fileName }
    }

    var fileName: String {
        let name = title
            .replacingOccurrences(of: "[\\\\/:*?\"<>|]", with: "_", options: .regularExpression)
            .prefix(50)
        return "\(name).json"
    }
}
