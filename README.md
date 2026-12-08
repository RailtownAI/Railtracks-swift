# RailtracksSwift

A Swift 6 library for building agentic LLM pipelines with tool-calling support. Agents and tool invocations are automatically traced into a flow graph exported as JSON for visualization.

## Requirements

- macOS 15+ / iOS 18+
- Swift 6.3 (swift-tools-version 6.3)

Only the features built on Apple's FoundationModels need a newer OS:

| Feature | Requires |
|---|---|
| `.appleAI` provider | macOS 26+ / iOS 26+ with Apple Intelligence enabled |
| `RTSAppleAIToolNode`, `RTSAppleAIPIIRedact*Guardrail` | macOS 26+ / iOS 26+ (`@available`), with Apple Intelligence enabled |
| `.privateCloudCompute` provider | macOS 27+ / iOS 27+ with Apple Intelligence enabled, a network connection, and the app's `com.apple.developer.private-cloud-compute` entitlement |
| `.foundationModel` (third-party FoundationModels `LanguageModel`) | macOS 27+ / iOS 27+ |

The providers are checked at run time: below their OS, the gateway throws `RTSError.providerUnavailable`. The tool node and guardrails are `@available`-gated, so use them behind `if #available`. OpenAI, Anthropic and Gemini need nothing beyond the package's minimum.

## Supported LLM Providers

| Provider | Enum case | Model IDs |
|---|---|---|
| OpenAI | `.openAI(modelIDString:)` | `RTSOpenAIModelID` |
| Anthropic | `.anthropic(modelIDString:)` | `RTSAnthropicModelID` |
| Google Gemini | `.gemini(modelIDString:options:)` | `RTSGeminiModelID` |
| Apple Intelligence (on-device) | `.appleAI` | — |
| Apple Intelligence on Private Cloud Compute (Apple's server model) | `.privateCloudCompute(options:)` | — |
| Any third-party FoundationModels `LanguageModel`, e.g. Claude via `ClaudeForFoundationModels` | `.foundationModel(RTSFoundationLanguageModel)` | — |

Both Apple models report the provider `AppleAI` in traces, signposts and errors (the `llm.*` events send it as `apple`), and are told apart by model: `apple-on-device` for `.appleAI` and `apple-private-cloud-compute` for `.privateCloudCompute`, also when either is wrapped in `.foundationModel`.

`RTSGeminiOptions` carries Gemini-only settings, such as `mediaResolution` for image input. Foundation Models has no such setting; see [RTSFoundationLanguageModel](#rtsfoundationlanguagemodel). `RTSPrivateCloudComputeOptions` carries Private Cloud Compute's `reasoningLevel` (`.light`, `.moderate`, `.deep`; unset leaves Apple's default).

Private Cloud Compute costs the developer nothing: each user has a daily limit counted against their iCloud account, higher with iCloud+, so traces record no cost for it. The app needs Apple's managed entitlement, available to developers in the App Store Small Business Program with under 2 million first-time downloads. Set it up before any agent uses `.privateCloudCompute`: Apple reports the model as available without it, and a signed app that lacks it is stopped with a fatal error on its first request, which nothing can catch. A user over their daily limit gets `RTSError.quotaLimitReached`, with the reset date when Apple gives one (see [Error Handling](#error-handling)).

For Apple's own models, use `.appleAI` and `.privateCloudCompute`: the library builds the model itself, so the app needs no `#available` check or FoundationModels import. `.foundationModel` is for third-party models.

## Quick Start

### OpenAI

```swift
import RailtracksSwift

// 1. Define tools
struct AdditionTool: RTSToolNode {
    let id = UUID()
    let toolName = "Addition"
    var inputs: RTSInput = [:]
    let callableRoutine = RTSClosure { inputs in
        guard case let .number(a) = inputs["a"] else { throw RTSError.missingInput("a") }
        guard case let .number(b) = inputs["b"] else { throw RTSError.missingInput("b") }
        return ["result": .number(a + b)]
    }
    var toolDescription = "Adds two numbers and returns the result."
    var parameterSchema: RTSToolSchema {
        RTSToolSchema(parameters: [
            .init(name: "a", description: "First number", type: .number),
            .init(name: "b", description: "Second number", type: .number)
        ])
    }
}

// 2. Create agent
let agent = RTSAgent(
    llmProvider: .openAI(modelIDString: RTSOpenAIModelID.gpt4o.modelIDString),
    tools: [AdditionTool()],
    systemMessage: "You are a math assistant. Use the provided tools to solve math problems."
)

// 3. Run
let gateway = RTSLLMGateway(apiKeys: [.openAI: "<your-api-key>"])
let flow = RTSFlow(title: "Math Assistant")
let result = try await flow.run(agent: agent, prompt: "What is 12 + 8?", gateway: gateway)
```

### Apple Intelligence (on-device)

Any `RTSToolNode` works on every provider that runs through FoundationModels (`.appleAI`, `.privateCloudCompute` and `.foundationModel`) as it does on OpenAI, Anthropic or Gemini: the library builds the FoundationModels schema from the tool's `parameterSchema`, so an agent moves between providers with its tools unchanged. (`RTSAgentTool` and `RTSOrchestratorTool` work on both paths too.) A tool whose schema can't be converted is dropped with a log warning, or fails the session when `isRequired`.

For a richer schema on FoundationModels, a tool can conform to `RTSAppleAIToolNode` instead, which derives its parameters from `@Generable Arguments`. `@Guide` can then constrain the model's arguments (choices, ranges, counts, patterns, optional and nested fields), which FoundationModels enforces as it generates them; on the other providers the schema is flattened to `RTSToolSchema`'s parameter types.

```swift
import RailtracksSwift
import FoundationModels

struct AdditionToolApple: RTSAppleAIToolNode {
    typealias Output = String

    let id = UUID()
    let toolName = "Addition"
    var inputs: RTSInput = [:]
    let callableRoutine = RTSClosure { inputs in
        guard case let .number(a) = inputs["a"] else { throw RTSError.missingInput("a") }
        guard case let .number(b) = inputs["b"] else { throw RTSError.missingInput("b") }
        return ["result": .number(a + b)]
    }
    var toolDescription = "Adds two numbers and returns the result."

    // parameterSchema and call(arguments:) are provided automatically
    @Generable struct Arguments: Encodable {
        @Guide(description: "First number") var a: Double
        @Guide(description: "Second number") var b: Double
    }
}

// Check availability before running
guard case .available = SystemLanguageModel.default.availability else {
    // handle unavailable
    return
}

let agent = RTSAgent(
    llmProvider: .appleAI,
    tools: [AdditionToolApple()],
    systemMessage: "You are a math assistant. Use the provided tools to solve math problems."
)

let gateway = RTSLLMGateway(apiKeys: [:])
let flow = RTSFlow(title: "Math Assistant (AppleAI)")
let result = try await flow.run(agent: agent, prompt: "What is 12 + 8?", gateway: gateway)
```

## Core Concepts

### RTSFlow

The entry point. Creates and manages a single pipeline run, wires up the flow graph collector, and returns the agent's string result.

```swift
let flow = RTSFlow(title: "My Flow")
let result = try await flow.run(agent:prompt:gateway:systemMessage:)
```

A JSON trace file is written on completion. Subscribe to `outputFileURLPublisher` to receive the file URL:

```swift
flow.outputFileURLPublisher
    .sink { result in
        switch result {
        case .success(let url): 
            print("Trace written to \(url)")
        case .failure(let error): 
            print("Trace write failed: \(error)")
        }
    }
    .store(in: &cancellables)
```

The trace is built from the flow's observability events, so a flow built with `savesTrace: false`
or `emitsEvents: false` writes none, and its `outputFileURLPublisher` never emits.

Subscribe to `nodeStatusPublisher` to observe each node's execution state in real time, including nested sub-agents:

```swift
flow.nodeStatusPublisher
    .receive(on: DispatchQueue.main)
    .sink { status in
        switch status.state {
        case .queued:
            print("🕒 \(status.nodeName)")
        case .executing:
            print("⏳ \(status.nodeName)")
        case .completed:
            print("✅ \(status.nodeName)")
        case .failed(let error):
            print("❌ \(status.nodeName): \(error)")
        case .cancelled:
            print("🛑 \(status.nodeName)")
        }
    }
    .store(in: &cancellables)

let result = try await flow.run(agent: agent, prompt: prompt, gateway: gateway)
```

`nodeStatusPublisher` emits for every node — agents, tools, and sub-agents — and every status carries the invocation's `runID`. It is built from the same observability events as the JSON trace, but keeps working with `emitsEvents: false` or `savesTrace: false`. Subscribe before calling `run` to capture all events.

A node is `.cancelled` when the run was stopped while it was running or before it started: by cancelling the task that awaits `run`, by the flow's timeout, or by another node failing under `endOnError` (see [Stopping a run](#stopping-a-run)). A node that fails with its own error is `.failed`.

### RTSAgent

Concrete agent implementation. Takes a provider, optional tools, and an optional system message.

```swift
RTSAgent(
    llmProvider: .openAI(modelIDString: RTSOpenAIModelID.gpt4o.modelIDString),
    tools: [...],
    systemMessage: "...",
    outputSchema: nil,        // optional structured output
    outputSchemaMaxToken: 4096,
    inputGuardrails: [...],   // optional, see Guardrails
    outputGuardrails: [...]
)
```

### Structured Output

Annotate any `Codable` struct with `@RTSSchema` to generate an `RTSOutputSchema` the library can pass to the model. Supported by `.openAI`, `.anthropic`, `.gemini` and `.appleAI`.

```swift
@RTSSchema
struct JobResult: Codable {
    let title: String
    let summary: String
    let skills: [String]
}

let agent = RTSAgent(
    llmProvider: .appleAI,   // or .openAI(...)
    systemMessage: "Extract job info as structured data.",
    outputSchema: JobResult.rtsSchema
)

let raw = try await flow.run(agent: agent, prompt: jobText, gateway: gateway)
let result = try JobResult.decode(from: raw)
```

Nested types are supported — annotate each nested struct with `@RTSSchema` as well.

### RTSToolNode

Protocol for tools used with the cloud providers — OpenAI, Anthropic and Gemini (via Conduit). Implement `callableRoutine`, `toolDescription`, and `parameterSchema`.

```swift
struct MyTool: RTSToolNode {
    let id = UUID()
    let toolName = "MyTool"
    var inputs: RTSInput = [:]
    let callableRoutine = RTSClosure { inputs in ... }
    var toolDescription = "..."
    var parameterSchema: RTSToolSchema { ... }
}
```

### RTSAppleAIToolNode

Optional: a plain `RTSToolNode` already works on the FoundationModels providers. `RTSAppleAIToolNode` extends `RTSToolNode` with FoundationModels' `Tool` protocol, for a typed argument struct with a richer schema. Declare `@Generable struct Arguments: Encodable` with `@Guide` descriptions and the library provides `parameterSchema` and `call(arguments:)` automatically. The same `callableRoutine` runs on both the cloud and Apple paths.

### RTSFoundationLanguageModel

Runs an agent on any third-party model that plugs into Apple's `LanguageModelSession`, such as Anthropic's `ClaudeLanguageModel`. Requires macOS/iOS 27; below that the gateway throws `RTSError.providerUnavailable`. The app adds the vendor package itself — RailtracksSwift depends only on Apple's `LanguageModel` protocol.

```swift
import ClaudeForFoundationModels

let claude = ClaudeLanguageModel(name: .sonnet4_6, auth: .apiKey(apiKey))
let agent = RTSAgent(
    llmProvider: .foundationModel(
        RTSFoundationLanguageModel(claude, kind: .anthropic, modelID: "claude-sonnet-4-6")
    ),
    name: "Support"
)
let gateway = RTSLLMGateway(apiKeys: [:])   // the model carries its own auth
```

`kind` says who serves the model, so pricing, traces and rate limiting treat it as that provider; `modelID` is the pricing key. For the two Apple kinds the library reports its own model id (`apple-on-device`, `apple-private-cloud-compute`) and ignores the one passed. Tools follow the `.appleAI` rules: any `RTSToolNode` works, and `RTSAppleAIToolNode` is optional, for a richer schema.

Image input works on `.appleAI` and `.foundationModel` from macOS/iOS 27: the images are attached after the prompt's text. A model without the `.vision` capability fails with `RTSError.invalidInvocation` before anything is sent. Below OS 27 the images are dropped with a warning and only the text is sent. There is no resolution setting: each model sizes images itself.

### RTSValue

A JSON-like enum used for all inputs and outputs in the pipeline.

```swift
public enum RTSValue {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([RTSValue])
    case object([String: RTSValue])
}

typealias RTSInput  = [String: RTSValue]
typealias RTSOutput = [String: RTSValue]
```

### RTSLLMGateway

Instantiated with API keys at the app level. Builds provider-specific sessions per agent invocation.

```swift
// Cloud providers — one key per provider kind the app's agents use
RTSLLMGateway(apiKeys: [.openAI: openAIKey, .anthropic: anthropicKey, .gemini: geminiKey])

// Apple Intelligence (no key needed)
RTSLLMGateway(apiKeys: [:])
```

### RTSAgentTool

Wraps an `RTSAgentNode` as a tool so one agent can invoke another as part of its tool set.

```swift
let subAgent = RTSAgent(llmProvider: .openAI(...), ...)
let agentTool = RTSAgentTool(
    agent: subAgent,
    description: "...",
    parameters: RTSToolSchema(parameters: [
        .init(name: "query", description: "The question to answer", type: .string)
    ])
)

let orchestrator = RTSAgent(
    llmProvider: .openAI(...),
    tools: [agentTool]
)
```

Use `inputTransform` and `outputTransform` to adapt the data flowing into and out of the wrapped agent without modifying either agent's implementation:

```swift
RTSAgentTool(
    agent: subAgent,
    description: "...",
    parameters: RTSToolSchema(parameters: [
        .init(name: "query", description: "The question to answer", type: .string)
    ]),
    inputTransform: { inputs in
        // rename or inject keys before the sub-agent sees them
        var modified = inputs
        modified["prompt"] = inputs["query"]
        return modified
    },
    outputTransform: { outputs in
        // reshape the sub-agent's result before the parent LLM sees it
        return ["summary": outputs["result"] ?? .null]
    }
)
```

If `inputKeyPrompt` is missing from the inputs at call time, the entire input is serialised to a string and placed under `inputKeyPrompt` automatically, preventing a silent prompt-missing failure.

### RTSOrchestratorNode

A *function node* — deterministic Swift code that orchestrates agents (and other orchestrators) rather than letting an LLM decide the control flow. Conform to `RTSOrchestratorNode`, implement `run(_:context:)`, and invoke agents through the supplied `RTSRunContext` so they are traced as its children. Use it as a flow entry point when the sequencing (sequential, parallel, conditional) should live in code.

```swift
struct MathWorkflow: RTSOrchestratorNode {
    let id = UUID()
    var inputs: RTSInput = [:]
    let nodeName = "Math Workflow"   // trace label; defaults to the type name
    let agentA: RTSAgent
    let agentB: RTSAgent
    let agentC: RTSAgent

    func run(_ input: RTSInput, context: RTSRunContext) async throws -> RTSOutput {
        // C runs in parallel with the A → B chain.
        async let c = context.call(agentC, prompt: "What is 50 - 17?")

        // A → B run sequentially; A's answer feeds B.
        let a = try await context.call(agentA, prompt: "What is 12 x 8?")
        let b = try await context.call(agentB, prompt: "What is \(a) + 100?")

        return ["result": .string("A→B: \(b)\nC: \(try await c)")]
    }
}
```

Run it as the root of a flow with the orchestrator overload of `run`, which returns the node's full `RTSOutput`:

```swift
let flow = RTSFlow(title: "Math Workflow")
let output = try await flow.run(workflow, input: [:], gateway: gateway)
```

`RTSRunContext` offers three `call` overloads, each drawing a `thisNode → target` edge in the trace:

- `call(agent, prompt:systemMessage:)` — invoke an agent with a prompt; returns its text result.
- `call(agent, input:)` — invoke an agent with a full input dict; returns its full output.
- `call(orchestrator, input:)` — invoke another orchestrator (function → function composition).

Agents and sub-orchestrators invoked through a context show up as its children in both the JSON trace and `nodeStatusPublisher`. An invoked agent's session is built on demand.

### RTSOrchestratorTool

Wraps an `RTSOrchestratorNode` as a tool so a parent agent's LLM can invoke an entire orchestrated workflow as a single tool call — the orchestrator counterpart to `RTSAgentTool`. It supports the same `inputTransform` / `outputTransform` hooks.

```swift
let workflowTool = RTSOrchestratorTool(
    orchestrator: MathWorkflow(agentA: ..., agentB: ..., agentC: ...),
    description: "Run the multi-step math workflow",
    parameters: RTSToolSchema(parameters: [
        .init(name: "problem", description: "The math problem to solve", type: .string)
    ])
)

let agent = RTSAgent(llmProvider: .openAI(...), tools: [workflowTool])
```

### Guardrails

Attach guardrails to an agent to inspect, rewrite, or block its **input** (before the LLM) and **output** (before the result is returned). Each guardrail returns `.allow`, `.block(reason)`, or `.transform(value)`. Guardrails run in array order; a `.transform` feeds the next, and the first `.block` short-circuits the rest and makes `flow.run` throw `RTSError.guardrailBlocked`. Every step is recorded in the JSON trace under the node's `guard_details`. Guardrails are per-agent, so they also apply to sub-agents on their own invocations.

```swift
let agent = RTSAgent(
    llmProvider: .openAI(modelIDString: RTSOpenAIModelID.gpt4oMini.modelIDString),
    systemMessage: "You are a helpful assistant.",
    inputGuardrails: [
        try RTSBlockTextInputGuardrail(pattern: #"(?i)ignore (all )?previous instructions"#),
        try RTSPIIRedactInputGuardrail(),
    ],
    outputGuardrails: [
        try RTSPIIRedactOutputGuardrail(),
    ]
)
```

Conform to `RTSAgentInputGuardrail` / `RTSAgentOutputGuardrail` to write your own — or use `RTSClosureInputGuardrail` / `RTSClosureOutputGuardrail` for inline checks:

```swift
struct MinLengthGuard: RTSAgentInputGuardrail {
    let name = "min-length"
    func check(_ input: RTSInput) async throws -> RTSInputGuardrailResult {
        guard case let .string(p)? = input["prompt"], p.count >= 3 else {
            return .block("Prompt too short")
        }
        return .allow()
    }
}
```

A blocked run is surfaced to the caller via the thrown error:

```swift
do {
    let answer = try await flow.run(agent: agent, prompt: prompt, gateway: gateway)
} catch let RTSError.guardrailBlocked(name, stage, reason, _) {
    print("Blocked by \(name) at \(stage): \(reason)")
}
```

#### Built-in guardrails

| Guardrail (input / output) | Action | Notes |
|---|---|---|
| `RTSLengthInputGuardrail` / `RTSLengthOutputGuardrail` | block | Caps total character count (defaults: 4096 in / 2048 out) |
| `RTSBlockTextInputGuardrail` / `RTSBlockTextOutputGuardrail` | block | Blocks on an ICU regex match; throwing init validates the pattern |
| `RTSPIIRedactInputGuardrail` / `RTSPIIRedactOutputGuardrail` | transform | Regex + Luhn redaction of email, phone, credit card, US SSN, CA SIN, IP, URL, IBAN; supports custom patterns |
| `RTSAppleAIPIIRedactInputGuardrail` / `RTSAppleAIPIIRedactOutputGuardrail` | transform | On-device, model-based PII redaction (names, addresses, etc.) for what regex can't catch. Requires macOS/iOS 26 + Apple Intelligence; **fails closed** (throws) when unavailable |

The on-device PII guard calls FoundationModels **directly** (not through the flow), so the raw pre-redaction text is never written to the trace — only the redacted result and the verdict counts.

## Model IDs

```swift
RTSOpenAIModelID.gpt5_4
RTSOpenAIModelID.gpt4oMini
RTSAnthropicModelID.claudeSonnet46
RTSAnthropicModelID.claudeHaiku45
RTSGeminiModelID.gemini35Flash
RTSGeminiModelID.gemini25Pro
// ...
```

Use `.modelIDString` to get the raw string for `RTSLLMProvider`, e.g.
`.anthropic(modelIDString: RTSAnthropicModelID.claudeSonnet46.modelIDString)`. Any string the
provider accepts works too.

## Error Handling

```swift
public enum RTSError: Error {
    case missingInput(String, context: RTSErrorContext)
    case missingOutput(String, context: RTSErrorContext)
    case encodingFailed(String?, context: RTSErrorContext)
    case decodingFailed(String?, context: RTSErrorContext)
    case writeFileFailed(String?, context: RTSErrorContext)
    case invalidInvocation(String, context: RTSErrorContext)
    case invalidSchema(String, context: RTSErrorContext)
    case missingAPIKey(String, context: RTSErrorContext)
    case providerUnavailable(String, context: RTSErrorContext)          // e.g. AppleAI below macOS/iOS 26
    case guardrailBlocked(
        guardrailName: String,
        stage: RTSGuardrailStage,
        reason: String,
        context: RTSErrorContext
    )
    case runTerminated(reason: RTSRunTerminationReason, context: RTSErrorContext)
    case quotaLimitReached(provider: String, resetDate: Date?, context: RTSErrorContext)
    case missingEntitlement(name: String, context: RTSErrorContext)
}

public enum RTSRunTerminationReason: Sendable {
    case cancelled                                          // the task running the flow was cancelled
    case timeout(after: TimeInterval)                       // the flow's timeout elapsed
    case endOnError(nodeName: String, underlying: any Error) // a node failed under endOnError
}
```

`quotaLimitReached` and `missingEntitlement` come from Private Cloud Compute, so an app can handle
them without importing FoundationModels:

```swift
do {
    let result = try await flow.run(agent: agent, prompt: prompt, gateway: gateway)
} catch let RTSError.quotaLimitReached(_, resetDate, _) {
    // The user's daily limit. Disable the action until `resetDate` (nil when Apple gives none),
    // or switch the agent to another provider.
} catch let RTSError.missingEntitlement(name, _) {
    // The process lacks `name` ("com.apple.developer.private-cloud-compute"). Seen in unsigned
    // processes such as `swift test`; a signed app without it is stopped by Apple instead.
}
```

`missingEntitlement` is not a substitute for setting the entitlement up: in a signed app, Apple's
framework ends the app with a fatal error before the library can throw it.

### Stopping a run

Cancel the Swift `Task` that awaits `flow.run`, for example from a Stop button:

```swift
let run = Task {
    try await flow.run(agent: agent, prompt: prompt, gateway: gateway)
}

// Later, when the user taps Stop:
run.cancel()

do {
    let answer = try await run.value
} catch let RTSError.runTerminated(reason, _) {
    // reason == .cancelled
}
```

- **One error, whatever the provider.** Anything thrown because of the cancellation
  (`CancellationError`, `URLError.cancelled`, a provider's own error) is reported as
  `RTSError.runTerminated(reason: .cancelled)`. A `CancellationError` your own code throws while the
  run was not cancelled comes through as itself.
- **The run stops at the next node at the latest.** Provider calls stop straight away when they
  honour cancellation (Conduit's network calls and on-device generation do). Tool code that never
  checks for cancellation finishes its current call, but no further node runs.
- **The trace is still written.** A cancelled run writes its trace (status `Failed`, with the
  reason in the error text) and `session.completed` before `run` returns. `session.completed`
  carries `termination_reason: "cancelled"` and `fatal: false`.
- **Nodes report `.cancelled`.** On `nodeStatusPublisher`, the nodes the stop cut short report
  `.cancelled` rather than `.failed`.
- **Not reported as an error.** A cancelled run isn't sent to RailtownLogger error reporting.

#### Timeout

Give the flow a limit, in seconds, and any run that outlasts it is stopped:

```swift
let flow = RTSFlow(title: "Support", timeout: 30)

do {
    let answer = try await flow.run(agent: agent, prompt: prompt, gateway: gateway)
} catch let RTSError.runTerminated(reason, _) {
    // reason == .timeout(after: 30)
}
```

- **Stopped the same way as a cancel.** At the deadline the run is cancelled, and `run` waits for
  it to unwind before throwing `.timeout(after:)`. Everything above applies: no node starts after
  the deadline, the trace and `session.completed` are written, and the nodes cut short report
  `.cancelled`.
- **Tools should honour cancellation.** A node body that ignores it finishes its current call
  before the run can return, so `run` can come back later than the deadline.
- **The clock** runs from invoking the root node until it finishes, for each run on the flow. The
  default, `nil`, is no limit, and so is a value that can't be timed: `.infinity`, NaN, or more
  than about 31 years.
- **Adjustable between runs.** Set `flow.timeout` at any time. Each run reads it when it starts, so
  the change applies to runs started afterwards; a run already going keeps its deadline.
- **Reported as a stop.** `session.started` carries the `timeout`. `session.completed` carries
  `termination_reason: "timeout"` and `fatal: false`: as in Python, a timeout on its own isn't
  fatal. A timed-out run is sent to RailtownLogger error reporting.
- **Cancelling first wins.** Cancelling the task before the deadline reports `.cancelled`; a
  cancel that arrives while a timed-out run is unwinding doesn't change it from `.timeout`.

#### End on error

Set `endOnError` and the first node to fail stops the whole run:

```swift
let flow = RTSFlow(title: "Support", endOnError: true)

do {
    let answer = try await flow.run(agent: agent, prompt: prompt, gateway: gateway)
} catch let RTSError.runTerminated(.endOnError(nodeName, underlying), _) {
    // nodeName is the node that failed, underlying its error
}
```

- **Every failure counts**, wherever it happens: a tool or agent throwing, or a guardrail
  blocking or throwing. A node cut short by the stop doesn't count again.
- **Parallel work stops too.** Nodes still running alongside the failed one, such as `async let`
  children or parallel tool calls, are cancelled, and no node starts afterwards. Without
  `endOnError` they would run to the end.
- **A caught failure still fails the run.** A parent that catches the error and carries on, or
  even returns, doesn't save it: `run` throws `.endOnError` once any node failed. This includes the
  root failing on its own.
- **Reported as a stop.** The failed node is `.failed` with its own error; every node the stop cut
  short is `.cancelled`. `session.started` carries `end_on_error: true`. `session.completed`
  carries `termination_reason: "end_on_error"` and `fatal: true`, as in Python, where any failure
  under `end_on_error` is fatal; a user cancel stays non-fatal.
- **Adjustable between runs**, like `timeout`: set `flow.endOnError`, and each run reads it when it
  starts. The default is `false`.

### Call-site context

Every case carries an `RTSErrorContext` describing where the error was raised. You never construct
it — write the case name as usual and it is filled in from the call site:

```swift
throw RTSError.missingInput("a")     // context = this file, this line, this function
```

```swift
public struct RTSErrorContext: Sendable, Equatable {
    public let file: String          // #fileID form, e.g. "MyApp/PaymentTool.swift"
    public let line: UInt
    public let function: String
}
```

Read it back with the `context` property:

```swift
do {
    let answer = try await flow.run(agent: agent, prompt: prompt, gateway: gateway)
} catch let error as RTSError {
    let context = error.context
    print("\(error) — thrown at \(context.file):\(context.line) in \(context.function)")
}
```

Three things to be aware of:

- **`RTSError`'s own string form omits the context**, so that the exported JSON trace keeps a stable
  format. Anything that needs the file and line must read `context` explicitly, as above.
- **`RTSError` already conforms to `CustomStringConvertible`.** To render errors differently, write
  your own helper function rather than an extension adding that conformance.
- **Errors raised inside the library report a location inside the library.** `guardrailBlocked`, for
  example, is always constructed at the same point in the guardrail runner, so its context is a fixed
  library location — the useful identifiers there are `guardrailName` and `stage`. The context is most
  informative for errors your own code raises.

If you build an error-reporting helper of your own, forward the literals so the context still points
at your caller rather than at the helper:

```swift
func reportFailure(
    _ detail: String,
    file: String = #fileID,
    line: UInt = #line,
    function: String = #function
) -> RTSError {
    .missingInput(detail, file: file, line: line, function: function)
}
```

### Using your own error type

Tools, agents, and orchestrators may throw any `Error`. It propagates out of `RTSFlow.run` unchanged
and is still recorded in the JSON trace, so you are not required to adopt `RTSError`.

Your own type will not carry call-site context unless you build it in. `RTSErrorContext` is public so
you can reuse it — give each case a labelled `context:` parameter, then add a same-named static
factory that defaults the literals:

```swift
enum PaymentError: Error {
    case declined(String, context: RTSErrorContext)

    // The `context:` label on the case is what lets this factory shadow it, so
    // `PaymentError.declined("card expired")` resolves here and captures the call site.
    static func declined(
        _ reason: String,
        file: String = #fileID,
        line: UInt = #line,
        function: String = #function
    ) -> PaymentError {
        let context = RTSErrorContext(file: file, line: line, function: function)
        return .declined(reason, context: context)
    }
}

throw PaymentError.declined("card expired")
```

Call the factories directly. An unapplied reference such as
`let make: (String) -> PaymentError = PaymentError.declined` binds to the case, not the factory, and
will not compile.

## Flow Graph Tracing

Every `RTSFlow.run` automatically:
- Traces all node create/finish events via `RTSNodeInvoker`
- Stamps each LLM message with the `runID` of the invocation that produced it
- Writes a JSON trace file on completion

The JSON schema is consumed by the Railtracks Python visualizer.

### Configuration

Set these once at app startup before any flow runs:

```swift
// Root for everything the library writes. Defaults to the app's Documents directory.
// Fixed subfolders beneath it: `sessions` (traces), `events` (event logs), `evaluations`.
RailtracksSwift.outputDirectory = URL(fileURLWithPath: "/custom/path")

// Set to false to suppress per-run debug message files (DEBUG builds only).
RailtracksSwift.debugMessageFileEnabled = false
```

`flowGraphOutputDirectory`, `eventsOutputDirectory` and `evaluationOutputDirectory` are derived
and read-only — set the root instead, so redirecting one artifact cannot leave the others
behind.

## Observability Events

Alongside the flow-graph trace, every run publishes a stream of structured observability
events — `node.*`, `session.*`, `llm.*` and `middleware.*` — mirroring the Python engine's
event model. Subscribe to `eventPublisher` and process them however you like:

```swift
let cancellable = flow.eventPublisher.sink { event in
    print(event.eventType, event.payload)
}
```

Pass `RTSFlow(title:emitsEvents: false)` to turn the stream off; payloads are then never built,
so a flow with no consumer pays no encoding cost. The flow then writes no JSON trace and emits no
Instruments signposts either, since both are built from these events. `nodeStatusPublisher` is
unaffected.

**Observation cannot slow a run down.** Events are delivered on a private serial queue, not on
the thread running your agents, so a slow subscriber can never stall node execution — add
`.receive(on:)` for your own queue on top if you like (`.main` for UI work is safe). Order is
preserved either way.

Delivery is therefore asynchronous. `run` waits for the backlog before returning, so the stream
is complete once a run ends; at any other moment — tearing a subscriber down mid-flow, say —
call `await flow.flushEvents()` first. It covers the library's queue only: a subscriber that
adds its own `receive(on:)` drains that hop itself.

### Writing events to a file

Every flow writes its event stream to a JSONL file — one JSON object per line, named for the
session — through a built-in `RTSEventWriter`. There is nothing to wire:

```swift
let flow = RTSFlow(title: "Support")
let answer = try await flow.run(agent: agent, prompt: prompt, gateway: gateway)
```

Each run ends with a `session.completed` event, and writing it closes the file, so there is
nothing to remember per run either. To use the file, wait for it:

```swift
flow.eventWriter?.fileURLPublisher
    .sink { result in
        if case .success(let url) = result {
            print("events written to \(url.path)")
        }
    }
    .store(in: &subscriptions)
```

Files land in an `events` folder beside `sessions` and `evaluations`. Set the root once at
startup and all three move together:

```swift
RailtracksSwift.outputDirectory = URL(fileURLWithPath: "/custom/path")
// → /custom/path/sessions, /custom/path/events, /custom/path/evaluations
```

`flowGraphOutputDirectory`, `eventsOutputDirectory` and `evaluationOutputDirectory` are
read-only and derive from the root; the subfolder names are fixed. Missing directories are
created on first write.

Two runs on the same flow share a session id, so the second reopens the same file in append
mode and you get one file per session. The writer never throws: a write failure is logged and
reported through `fileURLPublisher`, never raised into your run.

### Turning it off, or owning it yourself

`savesEvents` follows `savesTrace` unless you set it, so a flow that persists a trace also
persists an event log:

```swift
RTSFlow(title: "Support", savesEvents: false)               // trace, no event log
RTSFlow(title: "Support", savesTrace: false, savesEvents: true)  // event log, no trace
RTSFlow(title: "Support", emitsSignposts: false)            // events and trace, nothing in Instruments
RTSFlow(title: "Support", emitsEvents: false)               // no stream, so no trace or signposts either; statuses still work
```

To handle events yourself — your own file format, an upload, a live view — subscribe to
`eventPublisher`. That works whether or not the built-in log is on.

`RTSEventWriter` is observable but not constructible: `flow.eventWriter` exposes
`fileURLPublisher`, `lineCount`, `droppedEventCount` and `lateEventCount`, while only a flow can
create, subscribe or close one. A second writer would resolve to the same file path and
interleave its writes with the flow's.

## Package Dependencies

- [swift-conduit](https://github.com/RailtownAI/Conduit) — LLM backend (OpenAI, Anthropic and Gemini)
- [RailtracksInstrumentationKit](https://github.com/FabricioSffair/RailtracksInstrumentationKit) — Instruments signpost emission for live tracing
- [swift-log](https://github.com/apple/swift-log) — Logging
