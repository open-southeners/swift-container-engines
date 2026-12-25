import Foundation

/// Podman keeps no date for when an image arrived, so its images have no
/// `lastUsed`, and no build cache of its own: build steps are images.
struct PodmanReader {
    let tool: EngineTool

    private struct Image: Decodable {
        let id: String
        let tags: [String]?
        let digests: [String]?
        let size: Int64
        let containers: Int
        let isReadOnly: Bool?

        enum CodingKeys: String, CodingKey {
            case id = "Id"
            case tags = "RepoTags"
            case digests = "RepoDigests"
            case size = "Size"
            case containers = "Containers"
            case isReadOnly = "ReadOnly"
        }
    }

    private struct Volume: Decodable {
        let name: String
        let created: String?

        enum CodingKeys: String, CodingKey {
            case name = "Name"
            case created = "CreatedAt"
        }
    }

    /// `system df --verbose` in JSON, which versions up to 6.2 refuse to print.
    private struct Usage: Decodable {
        struct Image: Decodable {
            let id: String
            let uniqueSize: Int64

            enum CodingKeys: String, CodingKey {
                case id = "ImageID"
                case uniqueSize = "UniqueSize"
            }
        }

        struct Volume: Decodable {
            let name: String
            let size: Int64
            let links: Int

            enum CodingKeys: String, CodingKey {
                case name = "VolumeName"
                case size = "Size"
                case links = "Links"
            }
        }

        let images: [Image]
        let volumes: [Volume]

        enum CodingKeys: String, CodingKey {
            case images = "Images"
            case volumes = "Volumes"
        }
    }

    func status() async throws -> EngineStatus {
        let list = await tool.run("image", "ls", "--format", "json")
        guard list.succeeded else {
            // Podman's own words when its virtual machine is off or missing.
            if list.standardError.contains("Cannot connect to Podman") { return .notRunning }
            return .notUnderstood("image ls: \(list.standardError)")
        }
        let images = try JSONDecoder().decode([Image]?.self, from: list.data) ?? []
        let volumes = try await tool.json([Volume]?.self, "volume", "ls", "--format", "json") ?? []
        let usage = try? await tool.json(Usage.self, "system", "df", "--verbose", "--format", "json")
        // Last, so a container started meanwhile still protects what it uses.
        let inspected = try await InspectedContainer.all(from: tool)
        let containers = inspected.map(\.container)
        let usedImages = Set(inspected.map { Parsing.digest($0.image) })
        let uniqueSizes = Dictionary((usage?.images ?? []).map { (Parsing.digest($0.id), $0.uniqueSize) }) { first, _ in first }
        let volumeUsage = Dictionary((usage?.volumes ?? []).map { ($0.name, $0) }) { first, _ in first }

        return .ready(EngineInventory(
            runtime: .podman,
            containers: containers,
            // Read-only ones live in a store Podman can't change.
            images: images.filter { $0.isReadOnly != true }.map { image in
                let id = Parsing.digest(image.id)
                return EngineImage(
                    id: id, names: image.tags.flatMap { $0.isEmpty ? nil : $0 } ?? image.digests ?? [],
                    size: uniqueSizes[id] ?? image.size, sizeIncludesShared: uniqueSizes[id] == nil,
                    isInUse: usedImages.contains(id) || image.containers > 0
                )
            },
            volumes: volumes.map { volume in
                let users = Set(containers.filter { $0.volumes.contains(volume.name) }.map(\.id))
                return EngineVolume(
                    name: volume.name, size: volumeUsage[volume.name]?.size, created: Parsing.date(volume.created),
                    usedBy: users, hasUnknownUsers: (volumeUsage[volume.name]?.links ?? 0) > users.count
                )
            }
        ))
    }
}
