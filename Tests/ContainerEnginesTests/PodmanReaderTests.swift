import Foundation
import Testing
@testable import ContainerEngines

@Suite("Podman")
struct PodmanReaderTests {
    private func runner() throws -> FakeRunner {
        var runner = FakeRunner()
        runner.answer("image ls", try fixture("podman/images.json"))
        runner.answer("volume ls", try fixture("podman/volumes.json"))
        runner.answer("ps --all", try fixture("podman/ps.txt"))
        runner.answer("container inspect --size", try fixture("podman/containers.json"))
        runner.answer("system df", "", exitCode: 125, error: "Error: cannot combine --format and --verbose flags")
        return runner
    }

    @Test func readsEverything() async throws {
        let inventory = try #require(await ContainerEngine(runner: runner()).status(of: .podman).inventory)
        #expect(inventory.images == [
            EngineImage(id: "11".id, names: ["docker.io/library/postgres:17"], size: 450_000_000, sizeIncludesShared: true, isInUse: true),
            EngineImage(id: "22".id, names: ["localhost/app:dev"], size: 900_000_000, sizeIncludesShared: true, isInUse: false),
            EngineImage(id: "33".id, names: [], size: 250_000_000, sizeIncludesShared: true, isInUse: false),
        ])
        #expect(inventory.containers[1] == EngineContainer(
            id: "b2".id, name: "old-db", image: "docker.io/library/postgres:17", isStopped: true,
            volumes: ["old-pgdata"], size: 4096, lastUsed: date("2026-09-01T09:30:00Z")
        ))
        #expect(inventory.volumes.map(\.size) == [nil, nil, nil])
        #expect(!inventory.unusedItems().contains { $0.names == ["pod-infra"] })
    }

    @Test func usesExactSizesWhenGiven() async throws {
        var runner = try runner()
        runner.answer("system df", try fixture("podman/df.json"))
        let inventory = try #require(await ContainerEngine(runner: runner).status(of: .podman).inventory)
        #expect(inventory.images[1].size == 800_000_000)
        #expect(!inventory.images[1].sizeIncludesShared)
        #expect(inventory.volumes.map(\.size) == [52_428_800, 48_000_000, 7_340_032])
    }

    @Test func machineOff() async {
        var runner = FakeRunner()
        runner.answer("image ls", "", exitCode: 125, error: "Cannot connect to Podman. Please verify your connection…")
        #expect(await ContainerEngine(runner: runner).status(of: .podman) == .notRunning)
    }

    @Test func nothingThere() async throws {
        var runner = FakeRunner()
        for command in ["image ls", "volume ls"] { runner.answer(command, "[]") }
        runner.answer("ps --all", "")
        #expect(await ContainerEngine(runner: runner).status(of: .podman) == .ready(EngineInventory(runtime: .podman)))
    }
}
