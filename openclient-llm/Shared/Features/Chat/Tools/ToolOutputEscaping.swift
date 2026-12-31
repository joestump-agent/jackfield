//
//  ToolOutputEscaping.swift
//  openclient-llm
//
//  Created by Joe Stump on 29/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// File names and matched lines are data the model reads line by line, so control characters in
/// them are shown as escape sequences and cannot add lines or terminal sequences to a result.
nonisolated enum ToolOutputEscaping {
    static func escapingControls(in text: String) -> String {
        var result = String()
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            if let token = controlToken(for: scalar) {
                result += token
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func controlToken(for scalar: Unicode.Scalar) -> String? {
        switch scalar {
        case "\n": "\\n"
        case "\r": "\\r"
        case "\t": "\\t"
        case _ where scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value):
            String(format: "\\x%02X", scalar.value)
        default:
            nil
        }
    }
}
