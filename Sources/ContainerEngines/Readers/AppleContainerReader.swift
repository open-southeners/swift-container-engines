import Foundation

/// Apple's `container` gives neither sizes nor dates per item, so they come from
/// its data folder. Files are only read.
struct AppleContainerReader {
    let tool: EngineTool

    private struct SystemStatus: Decodable {
        struct Paths: Decodable {
            let appRoot: String
        }

        let status: String
        let paths: Paths?
    }

    private struct Descriptor: Decodable {
        let digest: String
    }

    private struct Container: Decodable {
        struct Configuration: Decodable {
            struct Image: Decodable {
                let reference: String
                let descriptor: Descriptor
            }

            struct Mount: Decodable {
                let source: String?
            }

            let image: Image
            let mounts: [Mount]
            let labels: [String: String]?
            let creationDate: String?
        }

        struct Status: Decodable {
            let state: String
            let startedDate: String?
        }

        let id: String
        let configuration: Configuration
        let status: Status
    }

    private struct Image: Decodable {
        struct Configuration: Decodable {
            let name: String
            let descriptor: Descriptor
        }

        let configuration: Configuration
        /// One per platform.
        let variants: [Descriptor]
    }

    private struct Volume: Decodable {
        struct Configuration: Decodable {
            let name: String
            let source: String
            let creationDate: String?
        }

        let configuration: Configuration
    }

    /// The parts of an image's index and manifests that name other files.
    private struct Manifest: Decodable {
        let manifests: [Descriptor]?
        let config: Descriptor?
        let layers: [Descriptor]?

        var references: [Descriptor] { (manifests ?? []) + (config.map { [$0] } ?? []) + (layers ?? []) }
    }

    func status() async throws -> EngineStatus {
        let answer = await tool.run("system", "status", "--format", "json")
        guard let system = try? JSONDecoder().decode(SystemStatus.self, from: answer.data) else {
            return .notUnderstood("system status: \(answer.standardOutput)\(answer.standardError)")
        }
        guard system.status == "running" else { return .notRunning }
        guard let root = system.paths.map({ URL(fileURLWithPath: $0.appRoot, isDirectory: true) }) else {
            return .notUnderstood("system status: no appRoot")
        }

        let listed = try await tool.json([Image].self, "image", "list", "--format", "json")
        let volumes = try await tool.json([Volume].self, "volume", "list", "--format", "json")
        // Last, so a container started meanwhile still protects what it uses.
        let containers = try await tool.json([Container].self, "list", "--all", "--format", "json")

        return .ready(EngineInventory(
            runtime: .appleContainer,
            containers: containers.map { container(from: $0, volumes: volumes, root: root) },
            images: images(from: listed, containers: containers, root: root),
            volumes: volumes.map { volume in
                EngineVolume(
                    name: volume.configuration.name,
                    size: DiskUsage.size(of: URL(fileURLWithPath: volume.configuration.source)),
                    created: Parsing.date(volume.configuration.creationDate),
                    usedBy: Set(containers.filter { mounts(volume, in: $0) }.map(\.id))
                )
            }
        ))
    }

    private func mounts(_ volume: Volume, in container: Container) -> Bool {
        container.configuration.mounts.contains { $0.source == volume.configuration.source }
    }

    private func container(from container: Container, volumes: [Volume], root: URL) -> EngineContainer {
        let folder = root.appendingPathComponent("containers").appendingPathComponent(container.id)
        // No stop date is given; the disk image stops changing when it stops.
        let dates = [
            DiskUsage.lastChange(in: folder), Parsing.date(container.status.startedDate),
            Parsing.date(container.configuration.creationDate),
        ]
        return EngineContainer(
            id: container.id, name: container.id, image: container.configuration.image.reference,
            isStopped: container.status.state == "stopped",
            volumes: volumes.filter { mounts($0, in: container) }.map(\.configuration.name),
            size: DiskUsage.size(of: folder), lastUsed: dates.compactMap { $0 }.max(),
            isBuilder: container.configuration.labels?["com.apple.container.resource.role"] == "builder"
        )
    }

    /// One image per digest: several names can stand for the same one.
    private func images(from listed: [Image], containers: [Container], root: URL) -> [EngineImage] {
        let blobs = root.appendingPathComponent("content/blobs/sha256")
        let snapshots = root.appendingPathComponent("snapshots")
        let usedNames = Set(containers.map(\.configuration.image.reference))
        let usedDigests = Set(containers.map { Parsing.digest($0.configuration.image.descriptor.digest) })
        let groups = Dictionary(grouping: listed) { Parsing.digest($0.configuration.descriptor.digest) }

        // The downloaded files and unpacked platforms each image needs, to count
        // only those no other image does.
        let files = groups.mapValues { group in
            var found = Set<URL>()
            var pending = group.flatMap { [$0.configuration.descriptor] + $0.variants }
                .compactMap { Parsing.fileName(ofDigest: $0.digest) }
            for digest in pending { found.insert(snapshots.appendingPathComponent(digest)) }
            while let digest = pending.popLast() {
                let blob = blobs.appendingPathComponent(digest)
                guard found.insert(blob).inserted, let manifest = Self.manifest(at: blob) else { continue }
                pending += manifest.references.compactMap { Parsing.fileName(ofDigest: $0.digest) }
            }
            return found
        }
        let uses = files.values.joined().reduce(into: [URL: Int]()) { $0[$1, default: 0] += 1 }

        return groups.map { digest, group in
            let names = group.map(\.configuration.name).sorted()
            return EngineImage(
                id: digest, names: names,
                size: files[digest, default: []].filter { uses[$0] == 1 }.compactMap(DiskUsage.size).reduce(0, +),
                lastUsed: Parsing.fileName(ofDigest: digest)
                    .flatMap { DiskUsage.modificationDate(of: blobs.appendingPathComponent($0)) },
                isInUse: usedDigests.contains(digest) || !usedNames.isDisjoint(with: names)
            )
        }
        .sorted { $0.names.lexicographicallyPrecedes($1.names) }
    }

    private static func manifest(at url: URL) -> Manifest? {
        // Layers can be gigabytes; an index or manifest is a few kilobytes.
        // Links aren't followed, and the read is capped whatever the size says.
        let limit = 1_000_000
        guard let length = DiskUsage.regularFileLength(of: url), length < limit,
              let file = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: limit) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }
}
