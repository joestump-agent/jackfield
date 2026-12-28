//
//  A2AUser.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 20/12/2026.
//  Copyright © 2026 Joe Stump. All rights reserved.
//

import Foundation

/// The signed-in principal an agent chat greets by. The legacy kagent transport that carried it is
/// gone, but the chat doubles still answer a current user, so the shape stays.
nonisolated struct A2AUser: Equatable, Sendable {
    var id: String?
    var label: String
}
