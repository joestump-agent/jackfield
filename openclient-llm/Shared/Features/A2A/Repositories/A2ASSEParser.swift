//
//  A2ASSEParser.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - A2ASSEParser

/// Reads Server-Sent Events out of the bytes of a response as they arrive. Each event's `data`
/// lines are joined with a newline; fields other than `data` and comment lines are ignored. An
/// event that the stream ends before a blank line is not delivered, as the format requires.
nonisolated struct A2ASSEParser {
    private var pendingLine: [UInt8] = []
    private var dataLines: [String] = []
    /// Set after a carriage return, so the line feed that follows it is not read as another end.
    private var isAfterCarriageReturn = false
    private var isFirstLine = true

    /// Feeds one chunk and answers the data of every event it completed.
    mutating func feed(_ data: Data) -> [String] {
        var events: [String] = []
        for byte in data {
            switch byte {
            case Self.lineFeed where isAfterCarriageReturn:
                isAfterCarriageReturn = false
            case Self.lineFeed, Self.carriageReturn:
                isAfterCarriageReturn = byte == Self.carriageReturn
                if let event = lineEnded() { events.append(event) }
            default:
                isAfterCarriageReturn = false
                pendingLine.append(byte)
            }
        }
        return events
    }

    // MARK: - Private

    private static let lineFeed: UInt8 = 0x0A
    private static let carriageReturn: UInt8 = 0x0D
    private static let byteOrderMark = "\u{FEFF}"

    /// Handles a complete line and answers the event a blank line closes, if any.
    private mutating func lineEnded() -> String? {
        var line = String(bytes: pendingLine, encoding: .utf8) ?? ""
        // A stream may open with a byte order mark, which belongs to no field.
        if isFirstLine {
            isFirstLine = false
            if line.hasPrefix(Self.byteOrderMark) { line.removeFirst() }
        }
        pendingLine.removeAll(keepingCapacity: true)
        guard !line.isEmpty else {
            guard !dataLines.isEmpty else { return nil }
            let event = dataLines.joined(separator: "\n")
            dataLines.removeAll(keepingCapacity: true)
            return event
        }
        guard line.hasPrefix(Self.dataPrefix) else { return nil }
        let value = String(line.dropFirst(Self.dataPrefix.count))
        dataLines.append(value.first == " " ? String(value.dropFirst()) : value)
        return nil
    }

    private static let dataPrefix = "data:"
}
