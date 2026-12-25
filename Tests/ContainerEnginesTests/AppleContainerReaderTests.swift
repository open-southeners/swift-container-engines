import Foundation
import Testing
@testable import ContainerEngines

@Suite("Apple container")
final class AppleContainerReaderTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("container-engines-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: root) }

    private func write(_ path: String, _ data: Data, _ modified: String = "2026-08-01T10:00:00Z") throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date(modified)], ofItemAtPath: url.path)
    }

    /// Two images that share one layer, one of them used by a stopped container.
    private func runner() throws -> FakeRunner {
        func blob(_ digest: String, _ json: String) throws { try write("content/blobs/sha256/\(digest)", Data(json.utf8)) }
        func ref(_ digest: String) -> String { #"{"digest":"sha256:\#(digest)"}"# }
        try blob("index1", #"{"manifests":[\#(ref("manifest1"))]}"#)
        try blob("index2", #"{"manifests":[\#(ref("manifest2"))]}"#)
        try blob("manifest1", #"{"config":\#(ref("config1")),"layers":[\#(ref("shared"))]}"#)
        try blob("manifest2", #"{"config":\#(ref("config2")),"layers":[\#(ref("shared")),\#(ref("own"))]}"#)
        try blob("config1", "{}")
        try blob("config2", "{}")
        try write("content/blobs/sha256/shared", Data(count: 4_000_000))
        try write("content/blobs/sha256/own", Data(repeating: 1, count: 1_000_000))
        try write("snapshots/manifest2/snapshot", Data(repeating: 1, count: 2_000_000))
        try write("containers/web/rootfs.ext4", Data(repeating: 1, count: 500_000), "2026-09-05T10:00:00Z")
        try write("volumes/data/volume.img", Data(repeating: 1, count: 300_000))

        let source = root.appendingPathComponent("volumes/data/volume.img").path
        func container(_ id: String, _ state: String, _ image: String, _ digest: String, labels: String = "{}", mount: String? = nil) -> String {
            #"{"id":"\#(id)","status":{"state":"\#(state)","networks":[],"startedDate":"2026-09-01T10:00:00Z"},"configuration":{"creationDate":"2026-07-01T10:00:00Z","labels":\#(labels),"mounts":[\#(mount.map { #"{"source":"\#($0)","type":{}}"# } ?? "")],"image":{"reference":"\#(image)","descriptor":\#(ref(digest))}}}"#
        }
        func image(_ name: String, _ index: String, _ manifest: String) -> String {
            #"{"id":"\#(index)","configuration":{"name":"\#(name)","descriptor":\#(ref(index))},"variants":[\#(ref(manifest))]}"#
        }
        var runner = FakeRunner()
        runner.answer("system status", #"{"status":"running","paths":{"appRoot":"\#(root.path)/"}}"#)
        runner.answer("image list", "[\(image("web:1", "index1", "manifest1")),\(image("tool:2", "index2", "manifest2")),\(image("tool:latest", "index2", "manifest2"))]")
        runner.answer("volume list", #"[{"id":"data","configuration":{"name":"data","sizeInBytes":549755813888,"creationDate":"2026-07-01T10:00:00Z","source":"\#(source)"}}]"#)
        runner.answer("list --all", "[\(container("web", "stopped", "web:1", "index1", mount: source)),\(container("buildkit", "running", "builder:1", "other", labels: #"{"com.apple.container.resource.role":"builder"}"#))]")
        return runner
    }

    @Test func readsEverything() async throws {
        let inventory = try #require(await ContainerEngine(runner: runner()).status(of: .appleContainer).inventory)

        let web = try #require(inventory.containers.first)
        #expect(web.isStopped && !web.isBuilder)
        #expect(web.volumes == ["data"])
        #expect(web.lastUsed == date("2026-09-05T10:00:00Z"))
        #expect(try #require(web.size) >= 500_000)
        #expect(inventory.containers[1].isBuilder)

        #expect(inventory.images.map(\.names) == [["tool:2", "tool:latest"], ["web:1"]])
        #expect(inventory.images.map(\.isInUse) == [false, true])
        #expect(inventory.images[0].lastUsed == date("2026-08-01T10:00:00Z"))
        // Its own layer and unpacked copy, not the 4 MB layer both use.
        let size = try #require(inventory.images[0].size)
        #expect((3_000_000..<3_900_000).contains(size))

        #expect(inventory.volumes.map(\.usedBy) == [["web"]])
        #expect(try #require(inventory.volumes[0].size) < 1_000_000)
    }

    @Test(arguments: ["unregistered", "not running"])
    func serviceOff(status: String) async {
        var runner = FakeRunner()
        runner.answer("system status", #"{"status":"\#(status)"}"#, exitCode: 1)
        #expect(await ContainerEngine(runner: runner).status(of: .appleContainer) == .notRunning)
    }
}
