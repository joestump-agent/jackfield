//
//  KagentUser.swift
//  openclient-llm
//
//  Created by Joe Stump on 14/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation

/// The signed-in user as kagent reports them through `GetCurrentUser`.
///
/// The same value `KagentAuthManager` keeps as its `principal`, so sign-in state and the
/// repository's answer can be compared directly.
typealias KagentUser = KagentPrincipal
