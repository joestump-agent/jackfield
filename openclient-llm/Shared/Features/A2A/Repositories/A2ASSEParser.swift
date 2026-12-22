//
//  A2ASSEParser.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

// MARK: - A2ASSEParser

/// Reads Server-Sent Events out of the bytes of a response as they arrive. Each event's `data`
/// lines are joined with a newline; fields other than `data` and comment lines are ignored. An
/// event that the stream ends before a blank line is not delivered, as the format requires.
nonisolated struct A2ASSEParser {
    /// How much one line may grow before a server that never sends a line ending exhausts
    /// memory: the line is dropped at the bound, and the stream goes on with the next one.
    nonisolated static let maximumLineBytes = 32 * 1_024 * 1_024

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
                if pendingLine.count > Self.maximumLineBytes {
                    pendingLine.removeAll(keepingCapacity: true)
                }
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
        // Undecodable bytes become the replacement character rather than a blank line, which
        // would end the event in the middle.
        var line = String(decoding: pendingLine, as: Unicode.UTF8.self)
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
        // A field is the part before the first colon and its value the part after; a line
        // with no colon names a field with an empty value, so a bare `data` line counts.
        guard let colon = line.firstIndex(of: ":") else {
            if line == Self.dataField { dataLines.append("") }
            return nil
        }
        guard line[..<colon] == Self.dataField else { return nil }
        var value = line[line.index(after: colon)...]
        if value.first == " " { value = value.dropFirst() }
        dataLines.append(String(value))
        return nil
    }

    private static let dataField = "data"
}
