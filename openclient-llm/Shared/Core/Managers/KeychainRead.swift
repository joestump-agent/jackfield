//
//  KeychainRead.swift
//  openclient-llm
//
//  Created by Joe Stump on 24/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The outcome of reading one stored value: the value, an entry that is genuinely absent, or a
/// read that failed. Telling the two apart lets a caller retry a failed read instead of treating
/// the entry as missing.
enum KeychainRead<Value>: Sendable where Value: Sendable {
    case found(Value)
    case notFound
    case failed
}
