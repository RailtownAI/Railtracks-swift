//
//  ErrorLocalizedDescriptionTests.swift
//  RailtracksSwiftTests
//
//  `RTSError` as `LocalizedError`: the message an app shows or logs through `localizedDescription`,
//  instead of Foundation's "The operation couldn't be completed" sentence. Its `description`, which
//  the trace's error strings come from, is unchanged.
//

import Foundation
import Testing
@testable import RailtracksSwift

@Suite struct ErrorLocalizedDescriptionTests {

    private struct PlainFailure: Error, CustomStringConvertible {
        var description: String {
            "PlainFailure(code: 7)"
        }
    }

    private struct ReadableFailure: Error, LocalizedError {
        var errorDescription: String? {
            "The search index is missing."
        }
    }

    @Test("A detail thrown as a sentence is the message as it is")
    func sentenceDetails() {
        #expect(RTSError.missingInput("Agent Search missing prompt").localizedDescription
            == "Agent Search missing prompt")
        #expect(RTSError.missingOutput("No output from Search").localizedDescription
            == "No output from Search")
        #expect(RTSError.invalidInvocation("Call it through the bridge").localizedDescription
            == "Call it through the bridge")
        #expect(RTSError.invalidSchema("Unsupported type").localizedDescription
            == "Unsupported type")
        #expect(RTSError.missingAPIKey("No API key provided for OpenAI").localizedDescription
            == "No API key provided for OpenAI")
        #expect(RTSError.providerUnavailable("Needs macOS 26").localizedDescription
            == "Needs macOS 26")
    }

    @Test("Encoding, decoding and writing say what failed, with the detail when there is one")
    func optionalDetails() {
        #expect(RTSError.encodingFailed().localizedDescription == "Encoding failed.")
        #expect(RTSError.encodingFailed("bad UTF-8").localizedDescription
            == "Encoding failed: bad UTF-8")
        #expect(RTSError.decodingFailed().localizedDescription == "Decoding failed.")
        #expect(RTSError.decodingFailed("not JSON").localizedDescription
            == "Decoding failed: not JSON")
        #expect(RTSError.writeFileFailed().localizedDescription == "Couldn't write the file.")
        #expect(RTSError.writeFileFailed("/tmp/trace.json").localizedDescription
            == "Couldn't write the file at /tmp/trace.json.")
    }

    @Test("A guardrail block names the guardrail, its stage and its reason")
    func guardrailBlocked() {
        let error = RTSError.guardrailBlocked(
            guardrailName: "Length",
            stage: .output,
            reason: "Longer than 500 characters"
        )

        #expect(error.localizedDescription
            == "The output guardrail \"Length\" blocked the run: Longer than 500 characters")
    }

    @Test("A stopped run says how it stopped")
    func runTerminated() {
        #expect(RTSError.runTerminated(reason: .cancelled).localizedDescription
            == "The run was cancelled.")
        #expect(RTSError.runTerminated(reason: .timeout(after: 30)).localizedDescription
            == "The run timed out after 30 seconds.")
        #expect(RTSError.runTerminated(reason: .timeout(after: 2.5)).localizedDescription
            == "The run timed out after 2.5 seconds.")
    }

    @Test("A timeout too large to count in whole seconds is written as it is, without crashing")
    func untimeableTimeout() {
        #expect(RTSError.runTerminated(reason: .timeout(after: .infinity)).localizedDescription
            == "The run timed out after inf seconds.")
        #expect(RTSError.runTerminated(reason: .timeout(after: 1e300)).localizedDescription
            == "The run timed out after 1e+300 seconds.")
    }

    @Test("A run ended by a failing node gives the node and the node's own message")
    func endOnError() {
        let readable = RTSError.runTerminated(
            reason: .endOnError(nodeName: "Search", underlying: ReadableFailure())
        )
        let plain = RTSError.runTerminated(
            reason: .endOnError(nodeName: "Search", underlying: PlainFailure())
        )

        #expect(readable.localizedDescription
            == "The run stopped because \"Search\" failed: The search index is missing.")
        #expect(plain.localizedDescription
            == "The run stopped because \"Search\" failed: PlainFailure(code: 7)")
    }

    @Test("A usage limit names the provider, and when it resets if known")
    func quotaLimitReached() {
        let resetDate = Date(timeIntervalSince1970: 1_800_000_000)
        let withReset = RTSError.quotaLimitReached(provider: "AppleAI", resetDate: resetDate)
        let withoutReset = RTSError.quotaLimitReached(provider: "AppleAI", resetDate: nil)

        #expect(withReset.localizedDescription
            == "AppleAI's usage limit was reached. It resets at 2027-01-15T08:00:00Z.")
        #expect(withoutReset.localizedDescription == "AppleAI's usage limit was reached.")
    }

    @Test("A missing entitlement names it")
    func missingEntitlement() {
        let error = RTSError.missingEntitlement(name: "com.apple.developer.private-cloud-compute")

        #expect(error.localizedDescription
            == "The app lacks the com.apple.developer.private-cloud-compute entitlement.")
    }

    @Test("Bridged to NSError, as Foundation and loggers see it, the message is the same")
    func bridged() {
        let error: any Error = RTSError.runTerminated(reason: .cancelled)

        #expect((error as NSError).localizedDescription == "The run was cancelled.")
    }

    @Test("The description, which the trace's error strings come from, is unchanged")
    func descriptionUnchanged() {
        #expect(String(describing: RTSError.runTerminated(reason: .cancelled))
            == "runTerminated(reason: cancelled)")
        #expect(String(describing: RTSError.missingAPIKey("No API key provided for OpenAI"))
            == "missingAPIKey(\"No API key provided for OpenAI\")")
    }
}
