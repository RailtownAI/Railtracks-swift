//
//  ExternalParentTests.swift
//  RailtracksSwiftTests
//
//  A run's link to a parent outside it (another process, device or service with a trace of its
//  own): `RTSFlow.run(…, externalParent:)` records it on `session.started` as `external_parent`,
//  so the two traces can be paired later. Ordinary runs are unchanged.
//

import Combine
import Foundation
import Synchronization
import Testing
@testable import RailtracksSwift

private struct ParentProbeOrchestrator: RTSOrchestratorNode {
    let id = UUID()
    var inputs: RTSInput = [:]

    func name() -> String {
        "Root"
    }

    func run(_ input: RTSInput, context: RTSRunContext) async throws -> RTSOutput {
        ["result": .string("done")]
    }
}

/// The events a flow published, appended from its publisher's queue.
private final class PublishedEvents: Sendable {
    private let events = Mutex<[RTSEvent]>([])

    func append(_ event: RTSEvent) {
        events.withLock { $0.append(event) }
    }

    var sessionStarted: [String: RTSValue]? {
        events.withLock { events in
            events.first { $0.eventType == "session.started" }?.payload
        }
    }
}

/// Keeps every event a flow publishes, for as long as the recorder lives.
private final class SessionEventRecorder {
    private let published = PublishedEvents()
    private let subscription: AnyCancellable

    init(_ flow: RTSFlow) {
        subscription = flow.eventPublisher.sink { [published] event in
            published.append(event)
        }
    }

    var sessionStarted: [String: RTSValue]? {
        published.sessionStarted
    }
}

extension RailtracksSwiftTestSuite {
    @Suite("External parent", .serialized)
    struct ExternalParentTests {

        private static let parent = RTSExternalParent(
            sessionID: UUID(),
            runID: UUID(),
            nodeID: UUID(),
            details: ["installation_id": .string("mac-a"), "attempt": .number(2)]
        )

        private static func expectLinked(
            _ payload: [String: RTSValue]?,
            to parent: RTSExternalParent,
            sourceLocation: SourceLocation = #_sourceLocation
        ) {
            let expected: RTSValue = .object([
                "session_id": .string(parent.sessionID.uuidString),
                "run_id": .string(parent.runID.uuidString),
                "node_id": .string(parent.nodeID.uuidString),
                "installation_id": .string("mac-a"),
                "attempt": .number(2),
            ])
            #expect(payload?["external_parent"] == expected, sourceLocation: sourceLocation)
        }

        @Test("An orchestrator run started for an outside parent records it on session.started")
        func orchestratorRun() async throws {
            RailtracksSwift.outputDirectory = FileManager.default.temporaryDirectory
            let flow = RTSFlow(title: "ExternalParent", savesTrace: false, emitsSignposts: false)
            let recorder = SessionEventRecorder(flow)

            _ = try await flow.run(
                ParentProbeOrchestrator(),
                input: [:],
                gateway: RTSLLMGateway(apiKeys: [:]),
                externalParent: Self.parent
            )

            Self.expectLinked(recorder.sessionStarted, to: Self.parent)
        }

        @Test("An agent run started for an outside parent records it on session.started")
        func agentRun() async throws {
            RailtracksSwift.outputDirectory = FileManager.default.temporaryDirectory
            let flow = RTSFlow(title: "ExternalParent", savesTrace: false, emitsSignposts: false)
            let recorder = SessionEventRecorder(flow)
            // No API key: the session can't be built, but `session.started` comes first.
            let agent = RTSAgent(llmProvider: .openAI(modelIDString: "gpt-4o"), name: "Agent")

            _ = try? await flow.run(
                agent: agent,
                prompt: "hello",
                gateway: RTSLLMGateway(apiKeys: [:]),
                externalParent: Self.parent
            )

            Self.expectLinked(recorder.sessionStarted, to: Self.parent)
        }

        @Test("An ordinary run's session.started has no external_parent key")
        func ordinaryRun() async throws {
            RailtracksSwift.outputDirectory = FileManager.default.temporaryDirectory
            let flow = RTSFlow(title: "NoParent", savesTrace: false, emitsSignposts: false)
            let recorder = SessionEventRecorder(flow)

            _ = try await flow.run(
                ParentProbeOrchestrator(),
                input: [:],
                gateway: RTSLLMGateway(apiKeys: [:])
            )

            let payload = try #require(recorder.sessionStarted)
            #expect(payload["external_parent"] == nil)
        }

        @Test("A detail can't overwrite the parent's IDs")
        func reservedKeys() {
            let sessionID = UUID()
            let parent = RTSExternalParent(
                sessionID: sessionID,
                runID: UUID(),
                nodeID: UUID(),
                details: ["session_id": .string("forged"), "origin": .string("flow")]
            )

            #expect(parent.details == ["origin": .string("flow")])
            let event = RTSSessionStartedEvent(
                sessionID: UUID().uuidString,
                flowName: "Flow",
                flowID: nil,
                sessionName: nil,
                entryPointName: "Root",
                timeout: nil,
                endOnError: false,
                saveState: false,
                externalParent: parent
            )
            guard case .object(let link)? = event.encodePayload()["external_parent"] else {
                Issue.record("no external_parent")
                return
            }
            #expect(link["session_id"] == .string(sessionID.uuidString))
            #expect(link["origin"] == .string("flow"))
        }
    }
}
