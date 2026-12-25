import Foundation

public struct CommandOutput: Sendable, Equatable {
    /// Exit status; `-1` when the command could not be started or timed out.
    public var exitCode: Int32
    public var standardOutput: String
    public var standardError: String

    public init(exitCode: Int32, standardOutput: String = "", standardError: String = "") {
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
    }

    var succeeded: Bool { exitCode == 0 }
    var data: Data { Data(standardOutput.utf8) }
}

/// Finds and runs the runtimes' commands. The app supplies it, so this package
/// never starts a program on its own.
public protocol EngineCommandRunner: Sendable {
    /// Absolute path of an executable file, or `nil` when it is not installed.
    /// Shell functions and aliases must not count.
    func locate(_ tool: String) async -> String?
    func run(_ executable: String, arguments: [String], timeout: Duration) async -> CommandOutput
}
