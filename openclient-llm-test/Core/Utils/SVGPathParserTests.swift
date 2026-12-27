//
//  openclient-llm-test
//
//  Created by Arturo Carretero Calvo on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//
//

import XCTest
@testable import openclient_llm

final class SVGPathParserTests: XCTestCase {
    // MARK: - Tests

    func test_parse_simpleIconsDocument_returnsViewBoxGeometry() throws {
        // Given
        let data = Data("""
        <svg fill="#181717" role="img" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><title>GitHub</title>\
        <path d="M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385z"/></svg>
        """.utf8)

        // When
        let geometry = try SVGPathParser.parse(data: data)

        // Then
        XCTAssertEqual(geometry.width, 24)
        XCTAssertEqual(geometry.height, 24)
        XCTAssertFalse(geometry.usesEvenOddFillRule)
        XCTAssertEqual(geometry.elements.count, 4)
        assertCurve(
            try XCTUnwrap(geometry.elements[1]),
            control1: CGPoint(x: 5.37, y: 0.297),
            control2: CGPoint(x: 0, y: 5.67),
            end: CGPoint(x: 0, y: 12.297)
        )
    }

    func test_parse_namespacedPathsAndFillRule_mergesElements() throws {
        // Given
        let data = Data("""
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0,0,10 20">\
        <path fill-rule="evenodd" d="M1 1h2v2z"/><path d="M5 5h1"/></svg>
        """.utf8)

        // When
        let geometry = try SVGPathParser.parse(data: data)

        // Then
        XCTAssertEqual(geometry.width, 10)
        XCTAssertEqual(geometry.height, 20)
        XCTAssertTrue(geometry.usesEvenOddFillRule)
        XCTAssertEqual(geometry.elements.count, 6)
    }

    func test_parse_rejectsUnusableDocuments() {
        // Then
        XCTAssertThrowsError(try SVGPathParser.parse(data: Data())) { XCTAssertEqual($0 as? SVGPathError, .empty) }
        let oversized = Data(repeating: 32, count: SVGPathParser.maximumDataSize + 1)
        XCTAssertThrowsError(try SVGPathParser.parse(data: oversized)) {
            XCTAssertEqual($0 as? SVGPathError, .empty)
        }
        XCTAssertThrowsError(try SVGPathParser.parse(data: Data("<svg><rect/></svg>".utf8))) {
            XCTAssertEqual($0 as? SVGPathError, .unsupported)
        }
        XCTAssertThrowsError(try SVGPathParser.parse(data: Data("<svg viewBox=\"0 0 24 24\"><path".utf8))) {
            XCTAssertEqual($0 as? SVGPathError, .malformed)
        }
        XCTAssertThrowsError(try SVGPathParser.parse(data: Data("<svg><path d=\"M1 1\"/></svg>".utf8))) {
            XCTAssertEqual($0 as? SVGPathError, .malformed)
        }
    }

    func test_elements_compactNumbersAndImplicitCommands_expandToAbsoluteCurves() throws {
        // When
        let elements = try SVGPathParser.elements(
            fromPathData: "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577z"
        )

        // Then
        XCTAssertEqual(elements.count, 5)
        assertCurve(
            elements[0],
            control1: CGPoint(x: 12, y: 0.297),
            control2: CGPoint(x: 12, y: 0.297),
            end: CGPoint(x: 12, y: 0.297)
        )
        assertCurve(
            elements[1],
            control1: CGPoint(x: 5.37, y: 0.297),
            control2: CGPoint(x: 0, y: 5.67),
            end: CGPoint(x: 0, y: 12.297)
        )
        assertCurve(
            elements[2],
            control1: CGPoint(x: 0, y: 17.6),
            control2: CGPoint(x: 3.438, y: 22.097),
            end: CGPoint(x: 8.205, y: 23.682)
        )
        assertCurve(
            elements[3],
            control1: CGPoint(x: 8.805, y: 23.795),
            control2: CGPoint(x: 9.025, y: 23.424),
            end: CGPoint(x: 9.025, y: 23.105)
        )
        XCTAssertEqual(elements[4], .close)
    }

    func test_elements_horizontalVerticalAndClose_followLines() throws {
        // When
        let elements = try SVGPathParser.elements(fromPathData: "M1 1h10v10 H 1,z")

        // Then
        XCTAssertEqual(elements, [
            .move(CGPoint(x: 1, y: 1)),
            .line(CGPoint(x: 11, y: 1)),
            .line(CGPoint(x: 11, y: 11)),
            .line(CGPoint(x: 1, y: 11)),
            .close
        ])
    }

    func test_elements_smoothCurves_reflectPreviousControls() throws {
        // When
        let elements = try SVGPathParser.elements(fromPathData: "M0 0C1 1 2 2 3 3S5 5 6 6T8 8")

        // Then
        XCTAssertEqual(elements.count, 4)
        assertCurve(
            elements[1],
            control1: CGPoint(x: 1, y: 1),
            control2: CGPoint(x: 2, y: 2),
            end: CGPoint(x: 3, y: 3)
        )
        assertCurve(
            elements[2],
            control1: CGPoint(x: 4, y: 4),
            control2: CGPoint(x: 5, y: 5),
            end: CGPoint(x: 6, y: 6)
        )
        assertCurve(
            elements[3],
            control1: CGPoint(x: 6, y: 6),
            control2: CGPoint(x: 6.0 + 2.0 / 3.0, y: 6.0 + 2.0 / 3.0),
            end: CGPoint(x: 8, y: 8)
        )
    }

    func test_elements_smoothCurves_withoutPreviousControl_reuseCurrentPoint() throws {
        // When
        let elements = try SVGPathParser.elements(fromPathData: "M0 0S4 4 6 6")

        // Then
        assertCurve(
            try XCTUnwrap(elements.last),
            control1: CGPoint(x: 0, y: 0),
            control2: CGPoint(x: 4, y: 4),
            end: CGPoint(x: 6, y: 6)
        )
    }

    func test_elements_quadraticCurve_convertsToCubic() throws {
        // When
        let elements = try SVGPathParser.elements(fromPathData: "m0 0q1 1 2 2")

        // Then
        assertCurve(
            try XCTUnwrap(elements.last),
            control1: CGPoint(x: 2.0 / 3.0, y: 2.0 / 3.0),
            control2: CGPoint(x: 4.0 / 3.0, y: 4.0 / 3.0),
            end: CGPoint(x: 2, y: 2)
        )
    }

    func test_elements_arc_tracesTheRequestedSweep() throws {
        // When
        let elements = try SVGPathParser.elements(fromPathData: "M12 0a12 12 0 0 1 0 24a12 12 0 0 1 0-24z")

        // Then
        XCTAssertEqual(elements.count, 6)
        assertCurve(
            try XCTUnwrap(elements[1]),
            control1: CGPoint(x: 18.627, y: 0),
            control2: CGPoint(x: 24, y: 5.373),
            end: CGPoint(x: 24, y: 12)
        )
        assertCurve(
            try XCTUnwrap(elements[2]),
            control1: CGPoint(x: 24, y: 18.627),
            control2: CGPoint(x: 18.627, y: 24),
            end: CGPoint(x: 12, y: 24)
        )
        assertCurve(
            try XCTUnwrap(elements[3]),
            control1: CGPoint(x: 5.373, y: 24),
            control2: CGPoint(x: 0, y: 18.627),
            end: CGPoint(x: 0, y: 12)
        )
        assertCurve(
            try XCTUnwrap(elements[4]),
            control1: CGPoint(x: 0, y: 5.373),
            control2: CGPoint(x: 5.373, y: 0),
            end: CGPoint(x: 12, y: 0)
        )
    }

    func test_elements_arc_scalesRadiiThatAreTooSmall() throws {
        // Given: a radius of 5 cannot span the 20-unit diameter, so the radii must grow to 10.
        // When
        let elements = try SVGPathParser.elements(fromPathData: "M0 0A5 5 0 0 1 20 0")

        // Then
        XCTAssertEqual(elements.count, 3)
        assertCurve(
            try XCTUnwrap(elements.last),
            control1: CGPoint(x: 15.523, y: -10),
            control2: CGPoint(x: 20, y: -5.523),
            end: CGPoint(x: 20, y: 0)
        )
    }

    func test_elements_arc_degenerateRadii_drawsLine() throws {
        let elements = try SVGPathParser.elements(fromPathData: "M0 0A0 5 30 1 0 10 10")
        XCTAssertEqual(elements, [.move(CGPoint(x: 0, y: 0)), .line(CGPoint(x: 10, y: 10))])
    }

    private var malformedCases: [(pathData: String, error: SVGPathError)] {
        [("M1 x", .malformed), ("M1 --2", .malformed), ("M1 1X2 2", .malformed)]
    }

    func test_elements_rejectsMalformedData() {
        for testCase in [(pathData: "", error: SVGPathError.empty)] + malformedCases {
            XCTAssertThrowsError(try SVGPathParser.elements(fromPathData: testCase.pathData)) {
                XCTAssertEqual($0 as? SVGPathError, testCase.error)
            }
        }
        XCTAssertThrowsError(try SVGPathParser.elements(fromPathData: "M0 0A5 5 0 2 1 10 0")) {
            XCTAssertEqual($0 as? SVGPathError, .malformed)
        }
        XCTAssertThrowsError(try SVGPathParser.elements(fromPathData: "M0 0C1 1e999 2 2 3 3")) {
            XCTAssertEqual($0 as? SVGPathError, .malformed)
        }
    }

    func test_elements_moreThanElementLimit_throwsTooLarge() {
        // Given
        let pathData = "M0 0" + String(repeating: "l1 1", count: SVGPathParser.maximumElementCount + 1)

        // Then
        XCTAssertThrowsError(try SVGPathParser.elements(fromPathData: pathData)) {
            XCTAssertEqual($0 as? SVGPathError, .tooLarge)
        }
    }

    // MARK: - Helpers

    private func assertCurve(
        _ element: SVGPathGeometry.Element,
        control1: CGPoint,
        control2: CGPoint,
        end: CGPoint,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let points: [(actual: CGPoint, expected: CGPoint)]
        switch element {
        case .curve(let actual1, let actual2, let actualEnd):
            points = [(actual1, control1), (actual2, control2), (actualEnd, end)]
        case .move(let actual), .line(let actual):
            points = [(actual, end)]
        case .close:
            return XCTFail("close is not a point", file: file, line: line)
        }
        for (actual, expected) in points {
            XCTAssertTrue(isApproximately(actual.x, expected.x), "x was \(actual.x)", file: file, line: line)
            XCTAssertTrue(isApproximately(actual.y, expected.y), "y was \(actual.y)", file: file, line: line)
        }
    }
}

private func isApproximately(_ value: CGFloat, _ expected: CGFloat) -> Bool {
    abs(value - expected) < 0.001
}
