//
//  MockFetchModelsUseCase.swift
//  openclient-llm
//
//  Created by Arturo Carretero Calvo on 30/03/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Foundation
@testable import openclient_llm

// Safety: Only used within serialized @MainActor test methods.
final class MockFetchModelsUseCase: FetchModelsUseCaseProtocol, @unchecked Sendable {
    // MARK: - Properties

    var result: Result<[LLMModel], Error> = .success([])
    var onExecute: (() -> Void)?
    var lastKnownModels: [LLMModel]?
    /// Reported before `gate`, as a catalog that a slower lookup still adds to.
    var usableModels: [LLMModel]?
    /// Holds the answer back until it opens.
    var gate: TestAsyncGate?
    private(set) var executeCallCount = 0

    // MARK: - Execute

    func execute() async throws -> [LLMModel] {
        try await execute { _ in }
    }

    func execute(onUsable: ([LLMModel]) -> Void) async throws -> [LLMModel] {
        executeCallCount += 1
        let answer = result
        onExecute?()
        if let usableModels { onUsable(usableModels) }
        guard let gate else { return try result.get() }
        await gate.wait()
        return try answer.get()
    }
}
