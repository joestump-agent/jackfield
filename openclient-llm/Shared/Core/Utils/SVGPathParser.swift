//
//  SVGPathParser.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import CoreGraphics
import Foundation

// MARK: - SVGPathGeometry

/// Outline of a single-color SVG built only from `<path>` elements, in the SVG's own units.
nonisolated struct SVGPathGeometry: Equatable, Sendable {
    nonisolated enum Element: Equatable, Sendable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)
        case close
    }

    let width: Double
    let height: Double
    let usesEvenOddFillRule: Bool
    let elements: [Element]

    /// One endpoint-defined elliptical arc command.
    nonisolated struct Arc: Hashable, Sendable {
        let start: CGPoint
        let end: CGPoint
        let radiusX: Double
        let radiusY: Double
        let rotationDegrees: Double
        let isLargeArc: Bool
        let isSweep: Bool
    }
}

// MARK: - SVGPathError

nonisolated enum SVGPathError: Error, Equatable {
    case empty
    case tooLarge
    case malformed
    case unsupported
}

// MARK: - SVGPathParser

nonisolated enum SVGPathParser {
    nonisolated static let maximumDataSize = 262_144
    nonisolated static let maximumElementCount = 20_000

    nonisolated static func parse(data: Data) throws -> SVGPathGeometry {
        guard !data.isEmpty, data.count <= maximumDataSize else { throw SVGPathError.empty }
        let delegate = SVGDocumentDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() else { throw SVGPathError.malformed }
        return try delegate.geometry()
    }

    /// Expands SVG path data (`d`) into absolute move, line, and cubic curve elements.
    nonisolated static func elements(fromPathData pathData: String) throws -> [SVGPathGeometry.Element] {
        var scanner = PathScanner(pathData)
        var builder = Builder()
        var command: Character?
        while !scanner.isAtEnd {
            if let next = scanner.nextCommand() {
                command = next
            }
            guard let command, let key = command.uppercased().first else { throw SVGPathError.malformed }
            try builder.apply(key: key, isRelative: command.isLowercase, scanner: &scanner)
        }
        guard builder.lastKey != nil else { throw SVGPathError.empty }
        guard builder.elements.count <= maximumElementCount else { throw SVGPathError.tooLarge }
        return builder.elements
    }

    /// Converts one SVG elliptical arc endpoint into cubic Bezier segments of at most 90 degrees, following
    /// the endpoint-to-center parameterization in the SVG implementation notes (F.6.5).
    nonisolated static func arcElements(_ arc: SVGPathGeometry.Arc) -> [SVGPathGeometry.Element] {
        guard let parameterized = parameterize(arc) else { return [.line(arc.end)] }
        let segmentCount = max(1, Int(ceil(abs(parameterized.sweepAngle) / (.pi / 2) - 1e-9)))
        let segmentAngle = parameterized.sweepAngle / Double(segmentCount)
        var elements: [SVGPathGeometry.Element] = []
        var fromAngle = parameterized.startAngle
        for _ in 0..<segmentCount {
            let toAngle = fromAngle + segmentAngle
            let alpha = 4 / 3 * tan((toAngle - fromAngle) / 4)
            let ellipse = parameterized.ellipse
            let control1 = ellipse.point(at: fromAngle).offset(by: ellipse.derivative(at: fromAngle), scale: alpha)
            let control2 = ellipse.point(at: toAngle).offset(by: ellipse.derivative(at: toAngle), scale: -alpha)
            elements.append(.curve(control1, control2, ellipse.point(at: toAngle)))
            fromAngle = toAngle
        }
        if case .curve(let control1, let control2, _) = elements.last {
            elements[elements.count - 1] = .curve(control1, control2, arc.end)
        }
        return elements
    }

    private nonisolated static func parameterize(
        _ arc: SVGPathGeometry.Arc
    ) -> ParameterizedArc? {
        let rotation = arc.rotationDegrees * .pi / 180
        let cosine = cos(rotation)
        let sine = sin(rotation)
        let startX = (cosine * (arc.start.x - arc.end.x) + sine * (arc.start.y - arc.end.y)) / 2
        let startY = (-sine * (arc.start.x - arc.end.x) + cosine * (arc.start.y - arc.end.y)) / 2
        var radiusX = abs(arc.radiusX)
        var radiusY = abs(arc.radiusY)
        guard radiusX.isFinite, radiusY.isFinite, radiusX > 0, radiusY > 0, arc.start != arc.end else { return nil }
        let scale = (startX * startX) / (radiusX * radiusX) + (startY * startY) / (radiusY * radiusY)
        if scale > 1 {
            let scaling = sqrt(scale)
            radiusX *= scaling
            radiusY *= scaling
        }
        let numerator = radiusX * radiusX * radiusY * radiusY
            - radiusX * radiusX * startY * startY
            - radiusY * radiusY * startX * startX
        let denominator = radiusX * radiusX * startY * startY + radiusY * radiusY * startX * startX
        let sign: Double = arc.isLargeArc == arc.isSweep ? -1 : 1
        let coefficient = sign * sqrt(max(0, numerator / denominator))
        let centerXPrime = coefficient * radiusX * startY / radiusY
        let centerYPrime = coefficient * -radiusY * startX / radiusX
        let ellipse = Ellipse(
            centerX: cosine * centerXPrime - sine * centerYPrime + (arc.start.x + arc.end.x) / 2,
            centerY: sine * centerXPrime + cosine * centerYPrime + (arc.start.y + arc.end.y) / 2,
            radiusX: radiusX,
            radiusY: radiusY,
            cosine: cosine,
            sine: sine
        )
        let startUnit = CGPoint(x: (startX - centerXPrime) / radiusX, y: (startY - centerYPrime) / radiusY)
        let endUnit = CGPoint(x: (-startX - centerXPrime) / radiusX, y: (-startY - centerYPrime) / radiusY)
        var sweepAngle = angle(between: startUnit, and: endUnit)
        if !arc.isSweep, sweepAngle > 0 { sweepAngle -= 2 * .pi }
        if arc.isSweep, sweepAngle < 0 { sweepAngle += 2 * .pi }
        return ParameterizedArc(
            ellipse: ellipse,
            startAngle: angle(between: CGPoint(x: 1, y: 0), and: startUnit),
            sweepAngle: sweepAngle
        )
    }

    nonisolated static func angle(between first: CGPoint, and second: CGPoint) -> Double {
        let firstLength = hypot(first.x, first.y)
        let secondLength = hypot(second.x, second.y)
        guard firstLength > 0, secondLength > 0 else { return 0 }
        let cosineValue = max(-1, min(1, (first.x * second.x + first.y * second.y) / (firstLength * secondLength)))
        let sign: Double = first.x * second.y - first.y * second.x < 0 ? -1 : 1
        return sign * acos(cosineValue)
    }
}

// MARK: - Private

private nonisolated struct ParameterizedArc {
    let ellipse: Ellipse
    let startAngle: Double
    let sweepAngle: Double
}

private nonisolated struct Ellipse {
    let centerX: Double
    let centerY: Double
    let radiusX: Double
    let radiusY: Double
    let cosine: Double
    let sine: Double

    func point(at angle: Double) -> CGPoint {
        CGPoint(
            x: centerX + radiusX * cos(angle) * cosine - radiusY * sin(angle) * sine,
            y: centerY + radiusX * cos(angle) * sine + radiusY * sin(angle) * cosine
        )
    }

    func derivative(at angle: Double) -> CGPoint {
        CGPoint(
            x: -radiusX * sin(angle) * cosine - radiusY * cos(angle) * sine,
            y: -radiusX * sin(angle) * sine + radiusY * cos(angle) * cosine
        )
    }
}

private nonisolated extension CGPoint {
    func offset(by direction: CGPoint, scale: Double) -> CGPoint {
        CGPoint(x: x + direction.x * scale, y: y + direction.y * scale)
    }
}

private nonisolated struct PathScanner {
    private let characters: [Character]
    private var index = 0

    init(_ text: String) {
        characters = Array(text)
    }

    var isAtEnd: Bool { index >= characters.count }

    mutating func nextCommand() -> Character? {
        skipSeparators()
        guard index < characters.count else { return nil }
        let character = characters[index]
        guard character.isLetter else { return nil }
        index += 1
        return character
    }

    mutating func readNumber() throws -> Double {
        skipSeparators()
        let start = index
        var isExponentPending = false
        var hasDecimalPoint = false
        var hasDigits = false
        while index < characters.count {
            let character = characters[index]
            if character.isNumber {
                hasDigits = true
                isExponentPending = false
            } else if character == "." && !hasDecimalPoint && !isExponentPending {
                hasDecimalPoint = true
            } else if character == "e" || character == "E", hasDigits {
                isExponentPending = true
            } else if character == "+" || character == "-", index == start || isExponentPending {
                isExponentPending = false
            } else {
                break
            }
            index += 1
        }
        guard hasDigits,
              let value = Double(String(characters[start..<index])),
              value.isFinite else {
            throw SVGPathError.malformed
        }
        return value
    }

    private mutating func skipSeparators() {
        while index < characters.count {
            let character = characters[index]
            guard character.isWhitespace || character == "," else { return }
            index += 1
        }
    }
}

private nonisolated struct Builder {
    private(set) var elements: [SVGPathGeometry.Element] = []
    var point = CGPoint.zero
    var lastKey: Character?
    private var subpathStart = CGPoint.zero
    private var lastControl: CGPoint?

    mutating func move(to target: CGPoint) {
        append(.move(target))
        point = target
        subpathStart = target
        lastControl = nil
    }

    mutating func line(to target: CGPoint) {
        guard lastKey != nil else {
            move(to: target)
            return
        }
        append(.line(target))
        point = target
        lastControl = nil
    }

    mutating func curve(to control1: CGPoint, _ control2: CGPoint, _ target: CGPoint) {
        append(.curve(control1, control2, target))
        lastControl = control2
        point = target
    }

    mutating func smoothCurve(to control2: CGPoint, _ target: CGPoint) {
        let control1 = lastKey == "C" || lastKey == "S" ? reflected(lastControl) : point
        curve(to: control1, control2, target)
    }

    mutating func quadraticCurve(control: CGPoint, to target: CGPoint) {
        let origin = point
        let first = CGPoint(
            x: origin.x + 2 / 3 * (control.x - origin.x),
            y: origin.y + 2 / 3 * (control.y - origin.y)
        )
        let second = CGPoint(
            x: target.x + 2 / 3 * (control.x - target.x),
            y: target.y + 2 / 3 * (control.y - target.y)
        )
        append(.curve(first, second, target))
        lastControl = control
        point = target
    }

    mutating func smoothQuadraticCurve(to target: CGPoint) {
        let control = lastKey == "Q" || lastKey == "T" ? reflected(lastControl) : point
        quadraticCurve(control: control, to: target)
    }

    mutating func apply(key: Character, isRelative: Bool, scanner: inout PathScanner) throws {
        let origin = point
        let arguments = try Self.arguments(for: key, scanner: &scanner)
        try apply(key: key, arguments: arguments, isRelative: isRelative, origin: origin)
        lastKey = key
    }

    private static func arguments(for key: Character, scanner: inout PathScanner) throws -> [Double] {
        let count: Int
        switch key {
        case "H", "V": count = 1
        case "M", "L", "T": count = 2
        case "S", "Q": count = 4
        case "C": count = 6
        case "A": count = 7
        case "Z": count = 0
        default: count = -1
        }
        guard count >= 0 else { throw SVGPathError.malformed }
        return try (0..<count).map { _ in try scanner.readNumber() }
    }

    private mutating func apply(
        key: Character,
        arguments: [Double],
        isRelative: Bool,
        origin: CGPoint
    ) throws {
        func point(at index: Int) -> CGPoint {
            let target = CGPoint(x: arguments[index], y: arguments[index + 1])
            return isRelative ? CGPoint(x: origin.x + target.x, y: origin.y + target.y) : target
        }
        switch key {
        case "M", "L", "H", "V":
            applyLineCommand(key, arguments: arguments, isRelative: isRelative, origin: origin, point: point)
        case "Z":
            close()
        default:
            try applyCurveCommand(key, arguments: arguments, origin: origin, point: point)
        }
    }

    private mutating func applyLineCommand(
        _ key: Character,
        arguments: [Double],
        isRelative: Bool,
        origin: CGPoint,
        point: (Int) -> CGPoint
    ) {
        switch key {
        case "M" where lastKey == nil:
            move(to: point(0))
        case "M", "L":
            line(to: point(0))
        case "H":
            line(to: CGPoint(x: isRelative ? origin.x + arguments[0] : arguments[0], y: origin.y))
        default:
            line(to: CGPoint(x: origin.x, y: isRelative ? origin.y + arguments[0] : arguments[0]))
        }
    }

    private mutating func applyCurveCommand(
        _ key: Character,
        arguments: [Double],
        origin: CGPoint,
        point: (Int) -> CGPoint
    ) throws {
        switch key {
        case "C":
            curve(to: point(0), point(2), point(4))
        case "S":
            smoothCurve(to: point(0), point(2))
        case "Q":
            quadraticCurve(control: point(0), to: point(2))
        case "T":
            smoothQuadraticCurve(to: point(0))
        case "A":
            guard arguments[3] == 0 || arguments[3] == 1, arguments[4] == 0 || arguments[4] == 1 else {
                throw SVGPathError.malformed
            }
            try arc(SVGPathGeometry.Arc(
                start: origin,
                end: point(5),
                radiusX: arguments[0],
                radiusY: arguments[1],
                rotationDegrees: arguments[2],
                isLargeArc: arguments[3] == 1,
                isSweep: arguments[4] == 1
            ))
        default:
            throw SVGPathError.malformed
        }
    }

    mutating func arc(_ arc: SVGPathGeometry.Arc) throws {
        guard arc.radiusX.isFinite, arc.radiusY.isFinite, arc.rotationDegrees.isFinite else {
            throw SVGPathError.malformed
        }
        for element in SVGPathParser.arcElements(arc) {
            append(element)
        }
        lastControl = nil
        point = arc.end
    }

    mutating func close() {
        append(.close)
        point = subpathStart
        lastControl = nil
    }

    private func reflected(_ control: CGPoint?) -> CGPoint {
        guard let control else { return point }
        return CGPoint(x: 2 * point.x - control.x, y: 2 * point.y - control.y)
    }

    private mutating func append(_ element: SVGPathGeometry.Element) {
        elements.append(element)
    }
}

private nonisolated final class SVGDocumentDelegate: NSObject, XMLParserDelegate {
    private var width: Double?
    private var height: Double?
    private var usesEvenOddFillRule = false
    private var pathData: [String] = []
    private var pathLength = 0

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch elementName.lowercased() {
        case "svg":
            if let viewBox = attributeDict["viewBox"], let size = Self.size(fromViewBox: viewBox) {
                width = size.width
                height = size.height
            } else {
                width = attributeDict["width"].flatMap { Double($0) }
                height = attributeDict["height"].flatMap { Double($0) }
            }
        case "path":
            guard let data = attributeDict["d"] else { return }
            pathData.append(data)
            pathLength += data.count
            if attributeDict["fill-rule"]?.lowercased() == "evenodd" {
                usesEvenOddFillRule = true
            }
        default:
            break
        }
    }

    func geometry() throws -> SVGPathGeometry {
        guard !pathData.isEmpty else { throw SVGPathError.unsupported }
        guard pathLength <= SVGPathParser.maximumDataSize else { throw SVGPathError.tooLarge }
        guard let width, let height, width.isFinite, height.isFinite, width > 0, height > 0 else {
            throw SVGPathError.malformed
        }
        let elements = try SVGPathParser.elements(fromPathData: pathData.joined(separator: " "))
        return SVGPathGeometry(
            width: width,
            height: height,
            usesEvenOddFillRule: usesEvenOddFillRule,
            elements: elements
        )
    }

    private nonisolated static func size(fromViewBox viewBox: String) -> (width: Double, height: Double)? {
        let values = viewBox
            .split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .compactMap { Double($0) }
        guard values.count == 4, values.allSatisfy(\.isFinite), values[2] > 0, values[3] > 0 else { return nil }
        return (values[2], values[3])
    }
}
