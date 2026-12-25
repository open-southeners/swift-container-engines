import Foundation

struct DockerReader {
    let tool: EngineTool

    private struct Version: Decodable {
        struct Server: Decodable {}
        let server: Server?

        enum CodingKeys: String, CodingKey {
            case server = "Server"
        }
    }

    /// `system df --verbose`. Every value is text, with sizes rounded.
    private struct Usage: Decodable {
        struct Image: Decodable {
            let id: String
            let uniqueSize: String
            let containers: String

            enum CodingKeys: String, CodingKey {
                case id = "ID"
                case uniqueSize = "UniqueSize"
                case containers = "Containers"
            }
        }

        struct Volume: Decodable {
            let name: String
            let size: String
            let links: String

            enum CodingKeys: String, CodingKey {
                case name = "Name"
                case size = "Size"
                case links = "Links"
            }
        }

        struct Cache: Decodable {
            let id: String
            let size: String
            let lastUsed: String
            let created: String
            let inUse: String
            let shared: String

            enum CodingKeys: String, CodingKey {
                case id = "ID"
                case size = "Size"
                case lastUsed = "LastUsedAt"
                case created = "CreatedAt"
                case inUse = "InUse"
                case shared = "Shared"
            }
        }

        let images: [Image]?
        let volumes: [Volume]?
        let buildCache: [Cache]?

        enum CodingKeys: String, CodingKey {
            case images = "Images"
            case volumes = "Volumes"
            case buildCache = "BuildCache"
        }
    }

    private struct InspectedImage: Decodable {
        struct Metadata: Decodable {
            let lastTagTime: String?

            enum CodingKeys: String, CodingKey {
                case lastTagTime = "LastTagTime"
            }
        }

        let id: String
        let tags: [String]?
        let digests: [String]?
        let metadata: Metadata?

        enum CodingKeys: String, CodingKey {
            case id = "Id"
            case tags = "RepoTags"
            case digests = "RepoDigests"
            case metadata = "Metadata"
        }
    }

    func status() async throws -> EngineStatus {
        // `podman-docker` installs Podman under Docker's name.
        if await tool.run("--version").standardOutput.lowercased().hasPrefix("podman") { return .notInstalled }

        // Prints the client's half and fails when the daemon is off.
        let version = await tool.run("version", "--format", "json")
        guard let parsed = try? JSONDecoder().decode(Version.self, from: version.data) else {
            return .notUnderstood("version: \(version.standardOutput)\(version.standardError)")
        }
        guard parsed.server != nil else { return .notRunning }

        let usage = try await tool.json(Usage.self, "system", "df", "--verbose", "--format", "json")
        let images = try await inspectedImages(usage.images ?? [])
        // After the images, so a container started meanwhile still protects its own.
        let inspected = try await InspectedContainer.all(from: tool)
        let containers = inspected.map(\.container)
        let usedImages = Set(inspected.map { Parsing.digest($0.image) })
        let usageByImage = Dictionary((usage.images ?? []).map { (Parsing.digest($0.id), $0) }) { first, _ in first }

        return .ready(EngineInventory(
            runtime: .docker,
            containers: containers,
            images: images.map { image in
                let id = Parsing.digest(image.id)
                let row = usageByImage[id]
                return EngineImage(
                    id: id, names: image.tags.flatMap { $0.isEmpty ? nil : $0 } ?? image.digests ?? [],
                    size: row.flatMap { Parsing.size($0.uniqueSize) },
                    lastUsed: Parsing.date(image.metadata?.lastTagTime),
                    isInUse: usedImages.contains(id) || (row.flatMap { Int($0.containers) } ?? 0) > 0
                )
            },
            volumes: (usage.volumes ?? []).map { volume in
                let users = Set(containers.filter { $0.volumes.contains(volume.name) }.map(\.id))
                return EngineVolume(
                    name: volume.name, size: Parsing.size(volume.size), usedBy: users,
                    hasUnknownUsers: (Int(volume.links) ?? 0) > users.count
                )
            },
            buildCache: (usage.buildCache ?? []).map { record in
                BuildCacheRecord(
                    // Docker marks records in use with a star.
                    id: record.id.hasSuffix("*") ? String(record.id.dropLast()) : record.id,
                    size: Parsing.size(record.size),
                    lastUsed: Parsing.date(record.lastUsed) ?? Parsing.date(record.created),
                    isInUse: record.inUse != "false", isShared: record.shared != "false"
                )
            }
        ))
    }

    private func inspectedImages(_ rows: [Usage.Image]) async throws -> [InspectedImage] {
        let ids = Set(rows.map(\.id)).sorted()
        guard !ids.isEmpty else { return [] }
        return try await tool.json([InspectedImage].self, ["image", "inspect"] + ids)
    }
}
