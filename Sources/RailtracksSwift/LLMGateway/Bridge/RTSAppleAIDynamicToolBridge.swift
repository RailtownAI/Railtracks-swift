//
//  RTSAppleAIDynamicToolBridge.swift
//  RailtracksSwift
//

import Foundation
import FoundationModels

/// Bridges any `RTSToolNode` to FoundationModels' `Tool`, with a schema built at runtime from its
/// `parameterSchema`, so a plain tool works on `.appleAI`, `.privateCloudCompute` and
/// `.foundationModel` as it does on the Conduit providers. The FoundationModels counterpart of
/// `RTSConduitToolBridge`; `AppleAISession.build` uses it for every tool that has no bridge of its
/// own (agent tools, orchestrator tools and `RTSAppleAIToolNode`s keep theirs).
///
/// Why not `RTSAppleAIToolBridge`: that bridge is generic over the tool's `Arguments` type and
/// takes its schema from that type, so the schema must be known when the tool is compiled (a
/// `@Generable` struct). A tool whose parameters are only known at runtime can't express them that way: its
/// arguments would have to be `GeneratedContent`, which is not `Encodable`, so
/// `RTSAppleAIToolNode`'s default `makeAppleAIBridge` returns `nil` and the tool would reach the
/// model unbridged, outside the invoker (no trace, events, cancellation or run stops). A tool
/// defined outside the library can't build an invoker-routed bridge of its own either, since
/// `RTSNodeInvoker.invokeTool` is internal. This bridge covers that case inside the library.
///
/// The arguments are decoded from their JSON into `RTSInput` as a whole, as the Conduit bridge
/// does, so array parameters (nested ones included) arrive intact.
@available(macOS 26, iOS 26, *)
struct RTSAppleAIDynamicToolBridge: Tool {
    typealias Arguments = GeneratedContent
    typealias Output = String

    /// Sanitized like the other bridges, so the model sees one identifier for the tool whichever
    /// provider is behind it; the node keeps the authored name for the trace.
    let name: String
    let description: String
    let parameters: GenerationSchema

    private let node: any RTSToolNode
    private let nodeInvoker: RTSNodeInvoker
    private let createdBy: any RTSAgentNode

    /// - Throws: When the tool's `parameterSchema` can't be converted to a FoundationModels schema.
    init(
        node: any RTSToolNode,
        nodeInvoker: RTSNodeInvoker,
        createdBy: any RTSAgentNode
    ) throws {
        self.name = RTSProviderSafeName.sanitized(node.name())
        self.description = node.toolDescription
        self.parameters = try node.parameterSchema.toFoundationModelsSchema()
        self.node = node
        self.nodeInvoker = nodeInvoker
        self.createdBy = createdBy
    }

    func call(arguments: GeneratedContent) async throws -> String {
        log.debug("🍎 RTSAppleAIDynamicToolBridge - \(node.name()) is called")
        let input = try JSONDecoder().decode(RTSInput.self, from: Data(arguments.jsonString.utf8))
        let output = try await nodeInvoker.invokeTool(node, input: input, createdBy: createdBy)
        guard let data = try? JSONEncoder().encode(output),
              let result = String(data: data, encoding: .utf8) else {
            throw RTSError.encodingFailed()
        }
        return result
    }
}
