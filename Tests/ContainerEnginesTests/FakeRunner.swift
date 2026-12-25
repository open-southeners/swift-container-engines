import Foundation
@testable import ContainerEngines

/// Answers with saved output, and with a failure for any command not expected.
struct FakeRunner: EngineCommandRunner {
    var answers: [String: CommandOutput] = [:]
    var isInstalled = true

    func locate(_ tool: String) async -> String? { isInstalled ? "/fake/\(tool)" : nil }

    func run(_ executable: String, arguments: [String], timeout: Duration) async -> CommandOutput {
        // Matched by the start, so IDs at the end needn't be repeated.
        let command = arguments.joined(separator: " ")
        let match = answers.keys.filter(command.hasPrefix).max { $0.count < $1.count }
        return match.flatMap { answers[$0] } ?? CommandOutput(exitCode: 125, standardError: "unexpected: \(command)")
    }

    mutating func answer(_ command: String, _ output: String, exitCode: Int32 = 0, error: String = "") {
        answers[command] = CommandOutput(exitCode: exitCode, standardOutput: output, standardError: error)
    }
}

func fixture(_ path: String) throws -> String {
    let url = Bundle.module.resourceURL!.appendingPathComponent("Fixtures").appendingPathComponent(path)
    return try String(contentsOf: url, encoding: .utf8)
}

func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

extension String {
    /// `"a1".id` is a 64-digit ID made of that pair.
    var id: String { String(repeating: self, count: 32) }
}
