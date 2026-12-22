//
//  A2AJSONValue.swift
//  openclient-llm
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

// MARK: - A2AJSONValue

/// One JSON value of a data part or of a message, task, artifact or part's metadata. The A2A
/// specification lets these hold any JSON, so they are carried as a typed value rather than an
/// unchecked `Any`. Agent-authored values are data: nothing reads them as an instruction.
nonisolated indirect enum A2AJSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([A2AJSONValue])
    case object([String: A2AJSONValue])

    // MARK: - Codable

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([A2AJSONValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: A2AJSONValue].self) {
            self = .object(object)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unsupported JSON value"
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    // MARK: - JSON

    /// The value as UTF-8 JSON, for sending in a message or comparing on the wire.
    func jsonUTF8Data() throws -> Data {
        try JSONEncoder().encode(self)
    }
}
