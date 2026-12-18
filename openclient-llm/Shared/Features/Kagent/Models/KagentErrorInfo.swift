//
//  KagentErrorInfo.swift
//  openclient-llm
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
import SwiftProtobuf

/// A `map<string, string>` field, in the shape the generator writes it.
private typealias StringToStringMap =
    SwiftProtobuf._ProtobufMap<SwiftProtobuf.ProtobufString, SwiftProtobuf.ProtobufString>

/// The `google.rpc.ErrorInfo` detail a2a-go attaches to every A2A error, read down to the fields
/// a refused send names. It is written by hand because the generated set covers the kagent and
/// A2A protos only, and googleapis is on its import path without being generated. The field
/// numbers and names must stay what `google/rpc/error_details.proto` declares, which is also
/// what the generator would emit for it.
nonisolated struct KagentErrorInfo: Sendable {
    /// The domain a2a-go names on the details of an A2A error.
    static let a2aProtocolDomain = "a2a-protocol.org"
    /// The reason a2a-go gives an operation the server will not take, which is what a refused
    /// send carries before kagent names the kind of refusal in the metadata.
    static let unsupportedOperationReason = "UNSUPPORTED_OPERATION"
    /// The metadata key kagent repeats the kind of refusal under.
    static let reasonKey = "reason"
    /// The metadata value of a send a busy session refused, which kagent says may be tried again.
    static let sendNotAcceptedReason = "KAGENT_SEND_NOT_ACCEPTED"
    /// The metadata key naming the milliseconds to wait before asking again, on a refusal that
    /// asks for a particular pause.
    static let retryAfterKey = "retryAfterMs"

    /// Why the server refused, as the proto names it.
    var reason: String = String()
    /// The body that chose the reason.
    var domain: String = String()
    /// What the server says about the refusal beyond the reason.
    var metadata: [String: String] = [:]

    var unknownFields = SwiftProtobuf.UnknownStorage()

    // SwiftProtobuf's Message protocol names `init()` as a requirement.
    // swiftlint:disable:next unneeded_synthesized_initializer
    init() {}
}

// MARK: - SwiftProtobuf.Message

nonisolated extension KagentErrorInfo: SwiftProtobuf._ProtoNameProviding {
    // SwiftProtobuf's name map, in the generator's own encoding.
    // swiftlint:disable:next identifier_name
    static let _protobuf_nameMap = SwiftProtobuf._NameMap(bytecode: "\0\u{1}reason\0\u{1}domain\0\u{1}metadata\0")
}

nonisolated extension KagentErrorInfo: SwiftProtobuf.Message, SwiftProtobuf._MessageImplementationBase {
    static let protoMessageName: String = "google.rpc.ErrorInfo"

    mutating func decodeMessage<D: SwiftProtobuf.Decoder>(decoder: inout D) throws {
        while let fieldNumber = try decoder.nextFieldNumber() {
            switch fieldNumber {
            case 1: try { try decoder.decodeSingularStringField(value: &self.reason) }()
            case 2: try { try decoder.decodeSingularStringField(value: &self.domain) }()
            case 3: try { try decoder.decodeMapField(fieldType: StringToStringMap.self, value: &self.metadata) }()
            default: break
            }
        }
    }

    func traverse<V: SwiftProtobuf.Visitor>(visitor: inout V) throws {
        if !self.reason.isEmpty {
            try visitor.visitSingularStringField(value: self.reason, fieldNumber: 1)
        }
        if !self.domain.isEmpty {
            try visitor.visitSingularStringField(value: self.domain, fieldNumber: 2)
        }
        if !self.metadata.isEmpty {
            try visitor.visitMapField(fieldType: StringToStringMap.self, value: self.metadata, fieldNumber: 3)
        }
        try unknownFields.traverse(visitor: &visitor)
    }

    static func == (lhs: KagentErrorInfo, rhs: KagentErrorInfo) -> Bool {
        if lhs.reason != rhs.reason { return false }
        if lhs.domain != rhs.domain { return false }
        if lhs.metadata != rhs.metadata { return false }
        if lhs.unknownFields != rhs.unknownFields { return false }
        return true
    }
}
