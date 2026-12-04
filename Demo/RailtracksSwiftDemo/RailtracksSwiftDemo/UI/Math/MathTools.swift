//
//  MathTools.swift
//  RailtracksSwiftDemo
//
//  Created by Mark Su on 2026-05-04.
//

import Foundation
import RailtracksSwift
import Logging

struct AdditionTool: RTSToolNode {
    let id = UUID()
    let toolName = "Addition"
    var inputs: RTSInput = [:]
    let callableRoutine = RTSClosure { inputs in
        guard case let .number(left) = inputs["first"] else {
            throw RTSError.missingInput("first")
        }
        guard case let .number(right) = inputs["second"] else {
            throw RTSError.missingInput("second")
        }
        let sum = left + right
        Log.debug("🔢+ Addition tool used!!!")
        return ["result": .number(sum)]
    }
    var toolDescription: String = "Adds two numbers and returns the result."
    var parameterSchema: RTSToolSchema {
        RTSToolSchema(
            parameters: [
                .init(name: "first", description: "First number to add", type: .number),
                .init(name: "second", description: "Second number to add", type: .number)
            ]
        )
    }

    /// Function `run` here is not needed in Tool execution flow.  The LLM call to tool does not use it.
    /// This function is mainly here if App side code wants to call the tool directly
    /// or for testing to verify correctness of such tool.
    func run(with first: Double, _ second: Double) async throws -> Double {
        let output = try await run(with: ["first": .number(first), "second": .number(second)])
        guard case .number(let result) = output["result"] else {
            throw RTSError.missingOutput("result")
        }
        return result
    }
}

struct SubtractionTool: RTSToolNode {
    let id = UUID()
    let toolName = "Subtraction"
    var inputs: RTSInput = [:]
    let callableRoutine = RTSClosure { inputs in
        guard case let .number(minuend) = inputs["first"] else {
            throw RTSError.missingInput("first")
        }
        guard case let .number(subtrahend) = inputs["second"] else {
            throw RTSError.missingInput("second")
        }
        let result = minuend - subtrahend
        Log.debug("🔢- Subtraction tool used!!!")
        return ["result": .number(result)]
    }
    var toolDescription: String = "Subtracts two numbers and returns the result."
    var parameterSchema: RTSToolSchema {
        RTSToolSchema(
            parameters: [
                .init(
                    name: "first",
                    description: "First number as minuend in subtraction",
                    type: .number
                ),
                .init(
                    name: "second",
                    description: "Second number as subtrahend in subtraction",
                    type: .number
                )
            ]
        )
    }
    
    /// Function `run` here is not needed in Tool execution flow.  The LLM call to tool does not use it.
    /// This function is mainly here if App side code wants to call the tool directly
    /// or for testing to verify correctness of such tool.
    func run(with first: Double, _ second: Double) async throws -> Double {
        let output = try await run(with: ["first": .number(first), "second": .number(second)])
        guard case .number(let result) = output["result"] else {
            throw RTSError.missingOutput("result")
        }
        return result
    }
}

struct MultiplicationTool: RTSToolNode {
    let id = UUID()
    let toolName = "Multiplication"
    var inputs: RTSInput = [:]
    let callableRoutine = RTSClosure { inputs in
        guard case let .number(left) = inputs["first"] else {
            throw RTSError.missingInput("first")
        }
        guard case let .number(right) = inputs["second"] else {
            throw RTSError.missingInput("second")
        }
        let result = left * right
        Log.debug("🔢* Multiplication tool used!!!")
        return ["result": .number(result)]
    }
    var toolDescription: String = "Multiplies two numbers and returns the result."
    var parameterSchema: RTSToolSchema {
        RTSToolSchema(
            parameters: [
                .init(name: "first", description: "First number to multiply", type: .number),
                .init(name: "second", description: "Second number to multiply", type: .number)
            ]
        )
    }
    
    /// Function `run` here is not needed in Tool execution flow.  The LLM call to tool does not use it.
    /// This function is mainly here if App side code wants to call the tool directly
    /// or for testing to verify correctness of such tool.
    func run(with first: Double, _ second: Double) async throws -> Double {
        let output = try await run(with: ["first": .number(first), "second": .number(second)])
        guard case .number(let result) = output["result"] else {
            throw RTSError.missingOutput("result")
        }
        return result
    }
}

struct DivisionTool: RTSToolNode {
    let id = UUID()
    let toolName = "Division"
    var inputs: RTSInput = [:]
    let callableRoutine = RTSClosure { inputs in
        guard case let .number(left) = inputs["first"] else {
            throw RTSError.missingInput("first")
        }
        guard case let .number(right) = inputs["second"] else {
            throw RTSError.missingInput("second")
        }
        guard right != 0 else {
            return ["result": .number(.nan)]
        }
        let result = left / right
        Log.debug("🔢/ Division tool used!!!")
        return ["result": .number(result)]
    }
    var toolDescription: String = "Divides two numbers and returns the result."
    var parameterSchema: RTSToolSchema {
        RTSToolSchema(
            parameters: [
                .init(
                    name: "first",
                    description: "First number as the dividend in division",
                    type: .number
                ),
                .init(
                    name: "second",
                    description: "Second number as the divisor in division",
                    type: .number
                )
            ]
        )
    }
    
    /// Function `run` here is not needed in Tool execution flow.  The LLM call to tool does not use it.
    /// This function is mainly here if App side code wants to call the tool directly
    /// or for testing to verify correctness of such tool.
    func run(with first: Double, _ second: Double) async throws -> Double {
        let output = try await run(with: ["first": .number(first), "second": .number(second)])
        guard case .number(let result) = output["result"] else {
            throw RTSError.missingOutput("result")
        }
        return result
    }
}
