//
//  KagentChatViewModel+Sessions.swift
//  openclient-llm
//
//  Created by Joe Stump on 16/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// How a chat names a new session, and how it reads a failure that ends one.
extension KagentChatViewModel {
    /// The title a new session gets from its first message: its first line, cut to 60 characters.
    /// kagent refuses a name that starts or ends with a separator or holds a control character,
    /// so the cut is trimmed again: it can end on the space between two words.
    static func sessionName(for text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var printable = String.UnicodeScalarView()
        for scalar in line.unicodeScalars {
            printable.append(CharacterSet.controlCharacters.contains(scalar) ? " " : scalar)
        }
        return String(String(printable).trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether a failure means the session is no longer the user's to read.
    static func invalidatesSession(_ error: KagentError) -> Bool {
        error == .unauthenticated || error == .invalidConfiguration(.signedOut)
    }
}
