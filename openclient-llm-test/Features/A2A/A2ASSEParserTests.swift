//
//  A2ASSEParserTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

@MainActor
final class A2ASSEParserTests: XCTestCase {
    // MARK: - Tests

    func test_feed_eventCutAcrossChunks_isDeliveredOnceWhole() {
        // Given
        var parser = A2ASSEParser()

        // When
        let first = parser.feed(Data("data: {\"jsonrpc\":\"".utf8))
        let second = parser.feed(Data([0x32, 0x2E, 0x30, 0x22, 0x7D]))
        let third = parser.feed(Data("\n\n".utf8))

        // Then
        XCTAssertEqual(first, [])
        XCTAssertEqual(second, [])
        XCTAssertEqual(third, ["{\"jsonrpc\":\"2.0\"}"])
    }

    func test_feed_severalEventsInOneChunk_answersEachInOrder() {
        // Given
        var parser = A2ASSEParser()

        // When
        let events = parser.feed(Data("data: one\n\ndata: two\n\n".utf8))

        // Then
        XCTAssertEqual(events, ["one", "two"])
    }

    func test_feed_everyLineEnding_deliversTheEvent() {
        // Given
        let endings = ["\n", "\r\n", "\r"]

        // Then
        for ending in endings {
            var parser = A2ASSEParser()
            let bytes = Array("data: x\(ending)\(ending)".utf8)
            var events: [String] = []
            // One byte at a time, so a carriage return and its line feed never arrive together.
            for byte in bytes { events += parser.feed(Data([byte])) }
            XCTAssertEqual(events, ["x"], ending.debugDescription)
        }
    }

    func test_feed_multiLineData_joinsTheLinesWithNewlines() {
        // Given
        var parser = A2ASSEParser()

        // When
        let events = parser.feed(Data("data: first\ndata: second\n\n".utf8))

        // Then
        XCTAssertEqual(events, ["first\nsecond"])
    }

    func test_feed_otherFieldsAndComments_areIgnored() {
        // Given
        var parser = A2ASSEParser()

        // When
        let events = parser.feed(Data(": keepalive\nevent: message\nid: 7\nretry: 100\ndata:x\n\n".utf8))

        // Then
        XCTAssertEqual(events, ["x"])
    }

    func test_feed_byteOrderMarkAtStart_isNotPartOfTheFirstField() {
        // Given
        var parser = A2ASSEParser()

        // When
        let events = parser.feed(Data("\u{FEFF}data: x\n\n".utf8))

        // Then
        XCTAssertEqual(events, ["x"])
    }

    func test_feed_eventWithoutTerminatingBlankLine_isNotDelivered() {
        // Given
        var parser = A2ASSEParser()

        // When
        let events = parser.feed(Data("data: complete\n\ndata: incomplete\n".utf8))

        // Then
        XCTAssertEqual(events, ["complete"])
    }

    func test_feed_fieldBetweenDataLines_isIgnoredAndTheEventGoesOn() {
        // Given
        var parser = A2ASSEParser()

        // When
        let events = parser.feed(Data("data: first\nevent: message\ndata: second\n\n".utf8))

        // Then
        XCTAssertEqual(events, ["first\nsecond"])
    }

    func test_feed_emptyDataLine_deliversAnEmptyEvent() {
        // Given
        var parser = A2ASSEParser()

        // When
        let events = parser.feed(Data("data:\n\n".utf8))

        // Then
        XCTAssertEqual(events, [""])
    }

    func test_feed_bareDataField_isAnEmptyDataField() {
        // Given
        var parser = A2ASSEParser()

        // When
        let events = parser.feed(Data("data\n\ndata: x\n\n".utf8))

        // Then
        XCTAssertEqual(events, ["", "x"])
    }

    func test_feed_lineWithUndecodableBytes_doesNotEndTheEvent() {
        // Given: 0xFF is not a valid UTF-8 start, and the line carries on past it.
        var parser = A2ASSEParser()
        var bytes = Array("data: ".utf8)
        bytes.append(0xFF)
        bytes.append(contentsOf: Array("x\"\n\n".utf8))

        // When
        let events = parser.feed(Data(bytes))

        // Then
        XCTAssertEqual(events, ["\u{FFFD}x\""])
    }

    func test_feed_lineThatNeverEnds_isDroppedAtTheBoundAndTheStreamGoesOn() {
        // Given: a server that never sends a line ending.
        var parser = A2ASSEParser()
        let overflow = Data(repeating: 0x61, count: A2ASSEParser.maximumLineBytes + 1_000)

        // When
        parser.feed(overflow)
        parser.feed(Data("\n".utf8))
        let events = parser.feed(Data("data: x\n\n".utf8))

        // Then: the bound holds, the dropped line ends, and the next event is read whole.
        XCTAssertEqual(events, ["x"])
    }
}
