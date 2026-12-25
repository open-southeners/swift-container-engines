import Foundation

/// `container inspect --size`, which Docker and Podman print alike.
struct InspectedContainer: Decodable {
    struct State: Decodable {
        let status: String
        let finishedAt: String?

        enum CodingKeys: String, CodingKey {
            case status = "Status"
            case finishedAt = "FinishedAt"
        }
    }

    struct Mount: Decodable {
        let type: String
        let name: String?

        enum CodingKeys: String, CodingKey {
            case type = "Type"
            case name = "Name"
        }
    }

    struct Config: Decodable {
        let image: String

        enum CodingKeys: String, CodingKey {
            case image = "Image"
        }
    }

    let id: String
    let name: String
    let created: String
    /// The image's ID.
    let image: String
    let state: State
    let mounts: [Mount]
    let config: Config
    let writableSize: Int64?
    /// Podman only.
    let isInfra: Bool?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case created = "Created"
        case image = "Image"
        case state = "State"
        case mounts = "Mounts"
        case config = "Config"
        case writableSize = "SizeRw"
        case isInfra = "IsInfra"
    }

    /// States in which removing the container can't interrupt anything. A state
    /// not listed here counts as active.
    private static let stoppedStates: Set = ["exited", "created", "dead", "stopped", "configured"]

    var container: EngineContainer {
        EngineContainer(
            id: id, name: name.hasPrefix("/") ? String(name.dropFirst()) : name, image: config.image,
            isStopped: Self.stoppedStates.contains(state.status.lowercased()),
            volumes: mounts.filter { $0.type == "volume" }.compactMap(\.name), size: writableSize,
            lastUsed: Parsing.date(state.finishedAt) ?? Parsing.date(created), isManaged: isInfra ?? false
        )
    }

    static func all(from tool: EngineTool) async throws -> [InspectedContainer] {
        do {
            return try await list(from: tool)
        } catch {
            // A container removed between the two commands fails the second one.
            return try await list(from: tool)
        }
    }

    private static func list(from tool: EngineTool) async throws -> [InspectedContainer] {
        let ids = try await tool.output(["ps", "--all", "--quiet", "--no-trunc"]).standardOutput
            .split(whereSeparator: \.isWhitespace).map(String.init)
        guard !ids.isEmpty else { return [] }
        return try await tool.json([InspectedContainer].self, ["container", "inspect", "--size"] + ids)
    }
}
