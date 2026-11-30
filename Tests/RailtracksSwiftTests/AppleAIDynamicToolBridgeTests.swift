//
//  AppleAIDynamicToolBridgeTests.swift
//  RailtracksSwiftTests
//
//  A plain `RTSToolNode` on the FoundationModels path (`.appleAI`, `.privateCloudCompute`,
//  `.foundationModel`): `AppleAISession.build` bridges it with a schema built at runtime from its
//  `parameterSchema`, instead of dropping it, and the bridge runs it through `RTSNodeInvoker`.
//  Nothing here reaches a model: tools are captured from the session factory and called directly.
//

import Foundation
import Synchronization
import Testing
@testable import RailtracksSwift
#if canImport(FoundationModels)
import FoundationModels
#endif

/// What a probe tool saw when it ran.
private final class ToolCalls: Sendable {
    private struct Call: Sendable {
        let input: RTSInput
        let invocationID: UUID?
    }

    private let calls = Mutex<[Call]>([])

    func record(_ input: RTSInput) {
        let call = Call(input: input, invocationID: RTSNodeInvoker.currentInvocationID)
        calls.withLock { $0.append(call) }
    }

    var inputs: [RTSInput] {
        calls.withLock { $0.map(\.input) }
    }

    var invocationIDs: [UUID?] {
        calls.withLock { $0.map(\.invocationID) }
    }
}

/// A plain tool: an `RTSToolNode` with no FoundationModels conformance.
private struct PlainTool: RTSToolNode {
    let id = UUID()
    var inputs: RTSInput = [:]
    let toolName: String
    let toolDescription = "Looks up documents by query and tags."
    let parameterSchema: RTSToolSchema
    let isRequired: Bool
    let callableRoutine: RTSClosure

    init(
        toolName: String = "Look Up",
        parameters: [RTSToolSchema.Parameter] = PlainTool.lookUpParameters,
        isRequired: Bool = false,
        calls: ToolCalls = ToolCalls()
    ) {
        self.toolName = toolName
        self.parameterSchema = RTSToolSchema(parameters: parameters)
        self.isRequired = isRequired
        self.callableRoutine = RTSClosure { input in
            calls.record(input)
            return ["result": .string("found")]
        }
    }

    static let lookUpParameters: [RTSToolSchema.Parameter] = [
        .init(name: "query", description: "What to look up", type: .string),
        .init(name: "tags", description: "Tags to filter by", type: .array(.string)),
    ]
}

private struct StubOrchestrator: RTSOrchestratorNode {
    let id = UUID()
    var inputs: RTSInput = [:]

    func name() -> String {
        "Sub Workflow"
    }

    func run(_ input: RTSInput, context: RTSRunContext) async throws -> RTSOutput {
        [:]
    }
}

#if canImport(FoundationModels)

/// An `RTSAppleAIToolNode` with `@Generable` arguments, which keeps its own bridge.
@available(macOS 26, iOS 26, *)
private struct TypedAppleTool: RTSAppleAIToolNode {
    typealias Output = String

    let id = UUID()
    var inputs: RTSInput = [:]
    let toolName = "Typed Add"
    let toolDescription = "Adds two numbers."
    let callableRoutine = RTSClosure { _ in
        [:]
    }

    @Generable
    struct Arguments: Encodable {
        @Guide(description: "First number")
        var a: Double
        @Guide(description: "Second number")
        var b: Double
    }
}

/// Keeps the tools `AppleAISession.build` hands to the session.
@available(macOS 26, iOS 26, *)
private final class CapturedTools: Sendable {
    private let tools = Mutex<[any Tool]>([])

    var all: [any Tool] {
        tools.withLock { $0 }
    }

    func factory() -> AppleAISession.MakeSession {
        { [self] _, tools in
            self.tools.withLock { $0 = tools }
            return LanguageModelSession(tools: tools)
        }
    }
}

#endif

extension RailtracksSwiftTestSuite {
    @Suite("AppleAI dynamic tool bridge")
    struct AppleAIDynamicToolBridgeTests {

        #if canImport(FoundationModels)

        @available(macOS 26, iOS 26, *)
        private static func build(
            _ tools: [any RTSToolNode],
            captured: CapturedTools
        ) throws -> [any RTSToolNode] {
            let agent = RTSAgent(llmProvider: .appleAI, name: "Root Agent", tools: tools)
            let (_, unsupported) = try AppleAISession.build(
                fromAgentTools: tools,
                invoker: RTSNodeInvoker(),
                createdBy: agent,
                makeSubSession: { _ in
                    throw RTSError.providerUnavailable("no sub-agents in this test")
                },
                sessionFactory: captured.factory(),
                supportsVision: false
            )
            return unsupported
        }

        @Test("A plain RTSToolNode is bridged, not dropped")
        func plainToolIsBridged() throws {
            guard #available(macOS 26, iOS 26, *) else {
                return
            }
            let captured = CapturedTools()

            let unsupported = try Self.build([PlainTool()], captured: captured)

            #expect(unsupported.isEmpty)
            let tool = try #require(captured.all.first)
            #expect(captured.all.count == 1)
            #expect(tool is RTSAppleAIDynamicToolBridge)
            #expect(tool.name == "Look_Up")
            #expect(tool.description == "Looks up documents by query and tags.")
        }

        @Test("The bridge's schema has the tool's parameters")
        func bridgeSchemaHasTheParameters() throws {
            guard #available(macOS 26, iOS 26, *) else {
                return
            }
            let captured = CapturedTools()
            _ = try Self.build([PlainTool()], captured: captured)
            let tool = try #require(captured.all.first)

            let encoded = try JSONEncoder().encode(tool.parameters)
            let schema = try #require(
                try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            )
            let properties = try #require(schema["properties"] as? [String: Any])
            #expect(Set(properties.keys) == ["query", "tags"])
        }

        @Test("Calling the bridge runs the tool through the invoker with the decoded arguments")
        func bridgeRunsTheToolThroughTheInvoker() async throws {
            guard #available(macOS 26, iOS 26, *) else {
                return
            }
            let calls = ToolCalls()
            let captured = CapturedTools()
            _ = try Self.build([PlainTool(calls: calls)], captured: captured)
            let bridge = try #require(captured.all.first as? RTSAppleAIDynamicToolBridge)
            let arguments = try GeneratedContent(json: #"{"query":"refunds","tags":["a","b"]}"#)

            let output = try await bridge.call(arguments: arguments)

            #expect(calls.inputs == [[
                "query": .string("refunds"),
                "tags": .array([.string("a"), .string("b")]),
            ]])
            // Bound by `invokeCore`, so the tool ran as a node, not as a bare closure.
            #expect(calls.invocationIDs.first.flatMap { $0 } != nil)
            let decoded = try JSONDecoder().decode(RTSOutput.self, from: Data(output.utf8))
            #expect(decoded == ["result": .string("found")])
        }

        @Test("A tool whose schema can't be converted is dropped, or fails the build when required")
        func unconvertibleSchema() throws {
            guard #available(macOS 26, iOS 26, *) else {
                return
            }
            // Two parameters with one name: FoundationModels refuses the schema.
            let duplicated: [RTSToolSchema.Parameter] = [
                .init(name: "query", description: "first", type: .string),
                .init(name: "query", description: "second", type: .number),
            ]
            let captured = CapturedTools()

            let unsupported = try Self.build(
                [PlainTool(parameters: duplicated)],
                captured: captured
            )

            #expect(unsupported.map(\.toolName) == ["Look Up"])
            #expect(captured.all.isEmpty)
            #expect(throws: RTSError.self) {
                _ = try Self.build(
                    [PlainTool(parameters: duplicated, isRequired: true)],
                    captured: CapturedTools()
                )
            }
        }

        @Test("Agent, orchestrator and typed AppleAI tools keep their own bridges")
        func existingBridgesAreUnchanged() throws {
            guard #available(macOS 26, iOS 26, *) else {
                return
            }
            let agentTool = RTSAgentTool(
                agent: RTSAgent(llmProvider: .appleAI, name: "Helper"),
                description: "helps",
                parameters: RTSToolSchema(parameters: [])
            )
            let orchestratorTool = RTSOrchestratorTool(
                orchestrator: StubOrchestrator(),
                description: "runs a sub-workflow",
                parameters: RTSToolSchema(parameters: [])
            )
            let captured = CapturedTools()

            let unsupported = try Self.build(
                [agentTool, orchestratorTool, TypedAppleTool(), PlainTool()],
                captured: captured
            )

            #expect(unsupported.isEmpty)
            let tools = captured.all
            #expect(tools.count == 4)
            #expect(tools.contains { $0 is RTSAppleAIAgentToolBridge })
            #expect(tools.contains { $0 is RTSAppleAIOrchestratorToolBridge })
            #expect(tools.contains { $0 is RTSAppleAIToolBridge<TypedAppleTool> })
            #expect(tools.filter { $0 is RTSAppleAIDynamicToolBridge }.count == 1)
        }

        #endif
    }
}
