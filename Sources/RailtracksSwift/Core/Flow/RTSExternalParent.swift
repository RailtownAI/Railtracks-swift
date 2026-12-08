//
//  RTSExternalParent.swift
//  RailtracksSwift
//

import Foundation

/// A run's parent outside it: another process, device or service, with a trace of its own, that
/// started this run. Pass it to `RTSFlow.run(…, externalParent:)` and the run records it on
/// `session.started` as `external_parent`, so a viewer can pair the two traces later.
///
/// The IDs are the parent's own (for a RailtracksSwift parent, its node's ``RTSNodeIdentity``),
/// and `details` holds anything else worth recording, such as which device or request it was:
///
/// ```json
/// "external_parent": {
///   "session_id": "…", "run_id": "…", "node_id": "…",
///   "request_id": "…"
/// }
/// ```
public struct RTSExternalParent: Sendable, Equatable {
    /// The keys the IDs are written under; a detail can't use them.
    static let reservedKeys: Set<String> = ["session_id", "run_id", "node_id"]

    /// The parent's session.
    public let sessionID: UUID
    /// The parent's run.
    public let runID: RTSRunID
    /// The parent's node that started this run.
    public let nodeID: UUID
    /// Anything else to record, written next to the IDs.
    public let details: [String: RTSValue]

    /// - Parameter details: Written next to the IDs. A detail named `session_id`, `run_id` or
    ///   `node_id` is dropped, so it can't overwrite an ID.
    public init(
        sessionID: UUID,
        runID: RTSRunID,
        nodeID: UUID,
        details: [String: RTSValue] = [:]
    ) {
        self.sessionID = sessionID
        self.runID = runID
        self.nodeID = nodeID
        let dropped = details.keys.filter { Self.reservedKeys.contains($0) }
        if !dropped.isEmpty {
            log.warning("⚠️ external parent details \(dropped.sorted()) dropped: reserved keys")
        }
        self.details = details.filter { !Self.reservedKeys.contains($0.key) }
    }

    /// The `external_parent` object: the details, then the IDs, in the core's UUID form.
    var encoded: RTSValue {
        var fields = details
        fields["session_id"] = .string(sessionID.uuidString)
        fields["run_id"] = .string(runID.uuidString)
        fields["node_id"] = .string(nodeID.uuidString)
        return .object(fields)
    }
}
