//
//  ConversationBackupFileDocument.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 13/07/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import SwiftUI
import UniformTypeIdentifiers

/// An exported backup, offered to the system's save panel as the file it was written to. The panel reads it off the main
/// thread and the wrapper maps it, so saving does not load the backup into memory either.
nonisolated struct ConversationBackupFileDocument: FileDocument {
    // MARK: - Properties

    static var readableContentTypes: [UTType] { [.json] }

    let file: URL

    // MARK: - Init

    init(file: URL) {
        self.file = file
    }

    /// Never used: an import reads its file with `ImportConversationsUseCase`.
    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.featureUnsupported)
    }

    // MARK: - FileDocument

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: file)
    }
}
