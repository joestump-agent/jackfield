//
//  KagentErrorTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 17/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import Connect
import SwiftProtobuf
import XCTest
@testable import openclient_llm

/// How `KagentError` reads a failed precondition, which means different things by the call that
/// carries it: a streamed send refuses a message the session cannot take yet and says it may be
/// asked again, while every other call, `CancelTask` among them, means the resource itself is not
/// in a state for the work.
@MainActor
final class KagentErrorTests: XCTestCase {
    func test_init_streamCode_readsASendRefusalFromTheA2ADetails() {
        // Given: kagent refuses a send, naming the pause a busy session asks for, or asking for
        // none when the session is held by a lifecycle operation.
        let busy = KagentTransportFixtures.sendRefusalConnectError(retryAfter: 0.1)
        let notReady = KagentTransportFixtures.sendRefusalConnectError(retryAfter: nil)

        // When
        let busyError = KagentError(streamCode: .failedPrecondition, error: busy)
        let notReadyError = KagentError(streamCode: .failedPrecondition, error: notReady)

        // Then
        XCTAssertEqual(busyError, .sendNotAccepted(retryAfter: 0.1))
        XCTAssertEqual(notReadyError, .sendNotAccepted(retryAfter: nil))
    }

    func test_init_streamCode_preconditionWithOtherDetails_mapsByStatus() {
        // Given: a refusal that names something else, a cancel of an ended run among them.
        var info = KagentErrorInfo()
        info.reason = "TASK_NOT_CANCELABLE"
        info.domain = KagentErrorInfo.a2aProtocolDomain
        let detail = ConnectError.Detail(type: KagentErrorInfo.protoMessageName, payload: try? info.serializedData())
        let cancel = ConnectError(code: .failedPrecondition, message: "gone", details: [detail])

        // Then
        XCTAssertEqual(KagentError(streamCode: .failedPrecondition, error: cancel), .failedPrecondition)
        XCTAssertEqual(KagentError(streamCode: .failedPrecondition, error: nil), .failedPrecondition)
    }

    func test_init_connectError_unaryPreconditionIgnoresSendRefusalDetails() {
        // Given: the refusal a stream would read as retryable, answering a unary call instead.
        let busy = KagentTransportFixtures.sendRefusalConnectError(retryAfter: 0.1)

        // Then: `CancelTask` keeps its reading of the status, the run already ended.
        XCTAssertEqual(KagentError(connectError: busy, responseCode: .failedPrecondition), .failedPrecondition)
    }
}
