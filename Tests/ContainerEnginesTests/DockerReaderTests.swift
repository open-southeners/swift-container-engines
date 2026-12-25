import Foundation
import Testing
@testable import ContainerEngines

@Suite("Docker")
struct DockerReaderTests {
    private func runner() throws -> FakeRunner {
        var runner = FakeRunner()
        runner.answer("--version", "Docker version 29.9.3, build 5457199")
        runner.answer("version", try fixture("docker/version.json"))
        runner.answer("system df --verbose", try fixture("docker/df.json"))
        runner.answer("image inspect", try fixture("docker/images.json"))
        runner.answer("ps --all", try fixture("docker/ps.txt"))
        runner.answer("container inspect --size", try fixture("docker/containers.json"))
        return runner
    }

    @Test func readsEverything() async throws {
        let inventory = try #require(await ContainerEngine(runner: runner()).status(of: .docker).inventory)

        #expect(inventory.containers == [
            EngineContainer(id: "a1".id, name: "db", image: "postgres:17", isStopped: false, volumes: ["pgdata"], size: 63, lastUsed: date("2026-07-01T08:00:00Z")),
            EngineContainer(id: "b2".id, name: "old-db", image: "postgres:17", isStopped: true, volumes: ["old-pgdata"], size: 1_234_567, lastUsed: date("2026-09-01T09:30:00Z")),
            EngineContainer(id: "c3".id, name: "never-started", image: "postgres:17", isStopped: true, size: 0, lastUsed: date("2026-07-01T08:00:00Z")),
        ])
        #expect(inventory.images == [
            EngineImage(id: "11".id, names: ["postgres:17"], size: 350_000_000, lastUsed: date("2026-10-01T10:00:00Z"), isInUse: true),
            EngineImage(id: "22".id, names: ["node:22", "node:lts"], size: 1_000_000_000, lastUsed: date("2026-08-01T10:00:00Z"), isInUse: false),
            EngineImage(id: "33".id, names: [], size: 250_000_000, isInUse: false),
            EngineImage(id: "44".id, names: ["mongo@sha256:" + "94".id], size: nil, lastUsed: date("2026-12-20T10:00:00Z"), isInUse: false),
        ])
        #expect(inventory.volumes == [
            EngineVolume(name: "pgdata", size: 52_430_000, usedBy: ["a1".id]),
            EngineVolume(name: "old-pgdata", size: 48_000_000, usedBy: ["b2".id]),
            EngineVolume(name: "orphan", size: 7_340_000),
        ])
        #expect(inventory.buildCache == [
            BuildCacheRecord(id: "k3cache", size: 5000, lastUsed: date("2026-12-01T08:00:00Z"), isInUse: true),
            BuildCacheRecord(id: "k1cache", size: 300_000_000, lastUsed: date("2026-08-01T08:00:00Z")),
            BuildCacheRecord(id: "k2cache", size: 100_000_000, lastUsed: date("2026-12-20T08:00:00Z"), isShared: true),
        ])
    }

    @Test func daemonOff() async throws {
        var runner = try runner()
        runner.answer("version", try fixture("docker/version-not-running.json"), exitCode: 1, error: "failed to connect")
        #expect(await ContainerEngine(runner: runner).status(of: .docker) == .notRunning)
    }

    @Test func notInstalled() async {
        #expect(await ContainerEngine(runner: FakeRunner(isInstalled: false)).status(of: .docker) == .notInstalled)
    }

    @Test("Podman installed under Docker's name isn't Docker")
    func podmanInDisguise() async throws {
        var runner = try runner()
        runner.answer("--version", "podman version 6.2.1")
        #expect(await ContainerEngine(runner: runner).status(of: .docker) == .notInstalled)
    }

    @Test("Failing or unknown output is reported, never read as empty", arguments: [
        "system df --verbose", "image inspect", "ps --all", "container inspect --size",
    ])
    func notUnderstood(command: String) async throws {
        for (output, code) in [("[{}]", Int32(0)), ("", 1)] where !(command == "ps --all" && code == 0) {
            var runner = try runner()
            runner.answer(command, output, exitCode: code, error: "boom")
            guard case .notUnderstood = await ContainerEngine(runner: runner).status(of: .docker) else {
                Issue.record("\(command) → \(output) was accepted")
                continue
            }
        }
    }

    @Test func volumeWithUsersNotListedIsNotUnused() async throws {
        var runner = try runner()
        runner.answer("ps --all", "")
        let inventory = try #require(await ContainerEngine(runner: runner).status(of: .docker).inventory)
        let unused = inventory.unusedItems().map(\.id)
        #expect(!unused.contains(.init(.volume, "pgdata")))
        #expect(unused.contains(.init(.volume, "orphan")))
        #expect(!unused.contains(.init(.image, "11".id)))
    }
}
