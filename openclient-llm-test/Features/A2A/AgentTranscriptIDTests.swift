//
//  AgentTranscriptIDTests.swift
//  openclient-llm-test
//
//  Created by Joe Stump on 27/12/2026.
//  Copyright © 2026 Arturo Carretero Calvo. All rights reserved.
//

import XCTest
@testable import openclient_llm

/// The id grammar of an agent chat's transcript rows: every builder round-trips through the
/// parser, and a stream id is scoped to its task only once.
final class AgentTranscriptIDTests: XCTestCase {
    // MARK: - Tests

    func test_builders_roundTrip_throughTheParser() {
        // Given
        let cases: [(rawValue: String, kind: AgentTranscriptID.Kind)] = [
            ("task-1/artifact-1", .reply(artifactID: "artifact-1")),
            ("task-1/artifact-1/thought", .thought(artifactID: "artifact-1")),
            ("task-1/artifact-1/0", .tool(artifactID: "artifact-1", index: 0)),
            ("task-1/artifact-1/a2ui/2", .a2ui(artifactID: "artifact-1", index: 2)),
            ("task-1/status", .status),
            ("task-1/end", .end),
            ("task-1/history/3", .history(index: 3)),
        ]

        // Then
        for expected in cases {
            let parsed = AgentTranscriptID(expected.rawValue)
            XCTAssertEqual(parsed?.taskID, "task-1", expected.rawValue)
            XCTAssertEqual(parsed?.kind, expected.kind, expected.rawValue)
            XCTAssertEqual(parsed?.rawValue, expected.rawValue)
        }
    }

    func test_builders_withoutATask_writeABareID() {
        // Given
        let cases: [(built: String, parsed: AgentTranscriptID?)] = [
            (AgentTranscriptID.reply(taskID: nil, artifactID: "a"), AgentTranscriptID(bare: "a")),
            (AgentTranscriptID.thought(taskID: "", artifactID: "a"), AgentTranscriptID(bare: "a/thought")),
            (AgentTranscriptID.tool(taskID: nil, artifactID: "a", index: 1), AgentTranscriptID(bare: "a/1")),
            (AgentTranscriptID.a2ui(taskID: nil, artifactID: "a", index: 1), AgentTranscriptID(bare: "a/a2ui/1")),
            (AgentTranscriptID.status(taskID: nil), AgentTranscriptID(bare: "status")),
            (AgentTranscriptID.history(taskID: nil, index: 0), AgentTranscriptID(bare: "history/0")),
        ]

        // Then: a bare id reads back as the row it is. It may also read as a task of the name of
        // its first part, which no agent sends as a task id, so scoping reads it bare first.
        XCTAssertEqual(cases.map(\.built), ["a", "a/thought", "a/1", "a/a2ui/1", "status", "history/0"])
        for expected in cases {
            XCTAssertEqual(expected.parsed?.taskID, "", expected.built)
            XCTAssertEqual(expected.parsed?.rawValue, expected.built)
        }
        XCTAssertNil(AgentTranscriptID("a"))
        XCTAssertNil(AgentTranscriptID("a/thought"))
    }

    func test_parser_anIDThatNamesNoTask_isNil() {
        XCTAssertNil(AgentTranscriptID("artifact-1"))
        XCTAssertNil(AgentTranscriptID("message-1"))
        XCTAssertNil(AgentTranscriptID(""))
    }

    func test_parser_aBareThoughtOrHistoryID_isNotReadAsATask() {
        XCTAssertNil(AgentTranscriptID("a/thought"))
        XCTAssertNil(AgentTranscriptID("a/history"))
        XCTAssertEqual(AgentTranscriptID(bare: "a/thought")?.kind, .thought(artifactID: "a"))
    }

    func test_parser_anArtifactIDHoldingASlash_keepsItWhole() {
        // Given: the kind is read from the end, so an artifact id may hold a slash.
        let parsed = AgentTranscriptID("task-1/reports/2026/summary")

        // Then
        XCTAssertEqual(parsed?.kind, .reply(artifactID: "reports/2026/summary"))
        XCTAssertEqual(parsed?.artifactID, "reports/2026/summary")
    }

    func test_artifactID_namesTheArtifactOfEveryArtifactRow() {
        XCTAssertEqual(AgentTranscriptID("t/a")?.artifactID, "a")
        XCTAssertEqual(AgentTranscriptID("t/a/thought")?.artifactID, "a")
        XCTAssertEqual(AgentTranscriptID("t/a/0")?.artifactID, "a")
        XCTAssertEqual(AgentTranscriptID("t/a/a2ui/0")?.artifactID, "a")
        XCTAssertNil(AgentTranscriptID("t/status")?.artifactID)
        XCTAssertNil(AgentTranscriptID("t/history/0")?.artifactID)
    }

    func test_thought_ofAReplyOrToolID_namesTheThinkingOfItsArtifact() {
        XCTAssertEqual(AgentTranscriptID.thought(of: "t/a"), "t/a/thought")
        XCTAssertEqual(AgentTranscriptID.thought(of: "t/a/0"), "t/a/thought")
        XCTAssertEqual(AgentTranscriptID.thought(of: "a"), "a/thought")
        XCTAssertNil(AgentTranscriptID.thought(of: "t/status"))
        XCTAssertNil(AgentTranscriptID.thought(of: "t/history/0"))
    }

    // MARK: - Scoping

    func test_scoped_bareID_namesTheTask() {
        XCTAssertEqual(AgentTranscriptID.scoped("a", to: "t"), "t/a")
        XCTAssertEqual(AgentTranscriptID.scoped("a/thought", to: "t"), "t/a/thought")
        XCTAssertEqual(AgentTranscriptID.scoped("a/0", to: "t"), "t/a/0")
        XCTAssertEqual(AgentTranscriptID.scoped("a/a2ui/0", to: "t"), "t/a/a2ui/0")
        XCTAssertEqual(AgentTranscriptID.scoped("status", to: "t"), "t/status")
    }

    func test_scoped_idAlreadyNamingTheTask_staysAsItIs() {
        XCTAssertEqual(AgentTranscriptID.scoped("t/a", to: "t"), "t/a")
        XCTAssertEqual(AgentTranscriptID.scoped("t/a/thought", to: "t"), "t/a/thought")
    }

    func test_scoped_idNamingAnotherTask_namesTheGivenTask() {
        // An artifact id that happens to start like a task is still scoped to the task at hand.
        XCTAssertEqual(AgentTranscriptID.scoped("x/a/thought", to: "t"), "t/x/a/thought")
    }

    func test_scoped_withoutATask_keepsTheBareID() {
        XCTAssertEqual(AgentTranscriptID.scoped("a", to: nil), "a")
        XCTAssertEqual(AgentTranscriptID.scoped("a/thought", to: ""), "a/thought")
    }
}
