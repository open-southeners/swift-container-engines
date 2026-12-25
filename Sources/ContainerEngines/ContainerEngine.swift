import Foundation

/// Reads what the container runtimes installed here hold. Only runs commands
/// that list things: nothing is changed, and no daemon or virtual machine is
/// started.
public struct ContainerEngine: Sendable {
    private let runner: any EngineCommandRunner

    public init(runner: any EngineCommandRunner) {
        self.runner = runner
    }

    public func status(of runtime: ContainerRuntime) async -> EngineStatus {
        guard let executable = await runner.locate(runtime.tool) else { return .notInstalled }
        let tool = EngineTool(executable: executable, runner: runner)
        do {
            return switch runtime {
            case .docker: try await DockerReader(tool: tool).status()
            case .podman: try await PodmanReader(tool: tool).status()
            case .appleContainer: try await AppleContainerReader(tool: tool).status()
            }
        } catch {
            return .notUnderstood(String(describing: error))
        }
    }
}

struct EngineError: Error, CustomStringConvertible {
    let description: String
}

/// One runtime's command, with the failures every reader handles alike.
struct EngineTool {
    let executable: String
    let runner: any EngineCommandRunner

    func run(_ arguments: String...) async -> CommandOutput {
        await run(arguments)
    }

    func run(_ arguments: [String]) async -> CommandOutput {
        // Measuring sizes can take a while with many images.
        await runner.run(executable, arguments: arguments, timeout: .seconds(120))
    }

    func output(_ arguments: [String]) async throws -> CommandOutput {
        let output = await run(arguments)
        guard output.succeeded else {
            throw EngineError(description: "\(arguments.joined(separator: " ")): \(output.standardError)")
        }
        return output
    }

    func json<Value: Decodable>(_ type: Value.Type, _ arguments: String...) async throws -> Value {
        try await json(type, arguments)
    }

    func json<Value: Decodable>(_ type: Value.Type, _ arguments: [String]) async throws -> Value {
        let output = try await output(arguments)
        do {
            return try JSONDecoder().decode(type, from: output.data)
        } catch {
            throw EngineError(description: "\(arguments.joined(separator: " ")): \(error)")
        }
    }
}
