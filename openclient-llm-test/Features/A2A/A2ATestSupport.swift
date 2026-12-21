//
//  A2ATestSupport.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// MARK: - A2A test support

struct A2ATestEnvelope: Decodable, Sendable {
    let jsonrpc: String
    let id: String
    let method: String
    let params: A2AJSONValue?

    /// One field of the parameters.
    func parameter(_ key: String) -> A2AJSONValue? {
        guard case .object(let fields)? = params else { return nil }
        return fields[key]
    }

    func stringParameter(_ key: String) -> String? {
        parameter(key)?.string
    }
}

extension A2AJSONValue {
    var string: String? {
        if case .string(let value) = self { value } else { nil }
    }

    var bool: Bool? {
        if case .bool(let value) = self { value } else { nil }
    }

    var integer: Int? {
        if case .number(let value) = self { Int(value) } else { nil }
    }
}
