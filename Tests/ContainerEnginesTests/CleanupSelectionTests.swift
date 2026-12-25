import Foundation
import Testing
@testable import ContainerEngines

@Suite("Cleanup selection")
struct CleanupSelectionTests {
    private let old = date("2026-08-01T00:00:00Z")
    private let recent = date("2026-12-20T00:00:00Z")
    private let limit = date("2026-11-25T00:00:00Z")

    private func inventory(_ runtime: ContainerRuntime = .docker) -> EngineInventory {
        EngineInventory(
            runtime: runtime,
            containers: [
                EngineContainer(id: "run", name: "run", image: "a", isStopped: false, volumes: ["live"], lastUsed: old),
                EngineContainer(id: "old", name: "old", image: "b", isStopped: true, volumes: ["shared"], size: 10, lastUsed: old),
                EngineContainer(id: "new", name: "new", image: "b", isStopped: true, volumes: ["shared"], size: 20, lastUsed: recent),
                EngineContainer(id: "pod", name: "pod", image: "b", isStopped: true, volumes: ["infra"], isManaged: true),
            ],
            images: [
                EngineImage(id: "used", names: ["a"], size: 1, lastUsed: old, isInUse: true),
                EngineImage(id: "old", names: ["c:1", "c:2"], size: 100, lastUsed: old, isInUse: false),
                EngineImage(id: "new", names: ["d"], size: 200, lastUsed: recent, isInUse: false),
                EngineImage(id: "undated", names: ["e"], size: nil, isInUse: false),
                EngineImage(id: "dangling", names: [], size: 400, lastUsed: recent, isInUse: false),
            ],
            volumes: [
                EngineVolume(name: "live", usedBy: ["run"]), EngineVolume(name: "shared", size: 5, usedBy: ["old", "new"]),
                EngineVolume(name: "infra", usedBy: ["pod"]), EngineVolume(name: "free", size: 7),
                EngineVolume(name: "unknown", hasUnknownUsers: true),
            ],
            buildCache: [
                BuildCacheRecord(id: "1", size: 1000, lastUsed: old), BuildCacheRecord(id: "2", size: 2000, lastUsed: recent),
                BuildCacheRecord(id: "3", size: 4000, lastUsed: old, isInUse: true),
                BuildCacheRecord(id: "4", size: 8000, lastUsed: old, isShared: true),
            ]
        )
    }

    @Test func listsOnlyWhatNothingUses() {
        #expect(inventory().unusedItems().map(\.id) == [
            .init(.container, "old"), .init(.container, "new"), .init(.volume, "shared"), .init(.volume, "free"),
            .init(.image, "old"), .init(.image, "new"), .init(.image, "undated"), .init(.image, "dangling"),
        ])
    }

    @Test("Unused takes old and dangling items, never volumes or items with no date")
    func unusedPreset() {
        let selection = CleanupSelection.unused(since: limit, in: inventory())
        #expect(selection.items.map(\.id) == [.init(.container, "old"), .init(.image, "old"), .init(.image, "dangling")])
        #expect(selection.size == 10 + 100 + 400 + 1000)
        #expect(!selection.hasUnknownSizes)
    }

    @Test("Everything still keeps volumes")
    func fullPreset() {
        let selection = CleanupSelection.everything(in: inventory())
        #expect(!selection.items.contains { $0.kind == .volume })
        #expect(selection.items.count == 6)
        #expect(selection.size == 30 + 700 + 3000)
        #expect(selection.hasUnknownSizes)
    }

    @Test("A volume goes only with every container that mounts it")
    func volumeRequiresItsContainers() {
        let volume = UnusedItem.ID(.volume, "shared")
        #expect(CleanupSelection([volume, .init(.container, "old")], in: inventory()).items.map(\.id) == [.init(.container, "old")])
        let all = CleanupSelection([volume, .init(.container, "old"), .init(.container, "new")], in: inventory())
        #expect(all.items.last?.id == volume)
    }

    @Test func thingsInUseCannotBeChosen() {
        let chosen: Set<UnusedItem.ID> = [.init(.container, "run"), .init(.volume, "live"), .init(.image, "used"), .init(.volume, "unknown")]
        #expect(CleanupSelection(chosen, in: inventory()).items.isEmpty)
    }

    @Test func dockerCommands() {
        let chosen: Set<UnusedItem.ID> = [.init(.image, "old"), .init(.image, "dangling"), .init(.volume, "free"), .init(.container, "old")]
        let selection = CleanupSelection(chosen, buildCache: .unused(since: limit), in: inventory())
        #expect(selection.commands(now: limit.addingTimeInterval(3600)).map(\.arguments) == [
            ["container", "rm", "old"], ["volume", "rm", "free"], ["image", "rm", "c:1", "c:2"], ["image", "rm", "dangling"],
            ["builder", "prune", "--all", "--force", "--filter", "until=3600s"],
        ])
    }

    @Test func appleCommands() {
        let chosen: Set<UnusedItem.ID> = [.init(.image, "old"), .init(.volume, "free"), .init(.container, "old")]
        #expect(CleanupSelection(chosen, in: inventory(.appleContainer)).commands().map(\.arguments) == [
            ["delete", "old"], ["volume", "delete", "free"], ["image", "delete", "c:1", "c:2"],
        ])
    }

    @Test func noCachePruneWithoutOldRecords() {
        let empty = EngineInventory(runtime: .docker, buildCache: [BuildCacheRecord(id: "2", size: 1, lastUsed: recent)])
        #expect(CleanupSelection.unused(since: limit, in: empty).commands().isEmpty)
    }

    @Test("Against a newer inventory, items in use, used again or renamed drop out")
    func staysCurrent() {
        let selection = CleanupSelection([.init(.container, "old"), .init(.container, "new"), .init(.image, "old"), .init(.image, "new"), .init(.image, "dangling")], in: inventory())
        let later = EngineInventory(
            runtime: .docker,
            containers: [
                EngineContainer(id: "old", name: "old", image: "b", isStopped: false),
                EngineContainer(id: "new", name: "new", image: "b", isStopped: true, lastUsed: recent.addingTimeInterval(60)),
            ],
            images: [
                EngineImage(id: "old", names: ["c:1"], isInUse: false), EngineImage(id: "new", names: ["d"], isInUse: true),
                EngineImage(id: "moved", names: ["c:2"], isInUse: false), EngineImage(id: "dangling", names: [], lastUsed: recent, isInUse: false),
            ]
        )
        #expect(selection.current(in: later).items.map(\.id) == [.init(.image, "dangling")])
    }

    @Test func parsing() {
        #expect(Parsing.date("2026-08-01 10:00:00.5 +0200 CEST") == date("2026-08-01T08:00:00Z"))
        #expect(Parsing.date("2026-08-01T10:00:00-05:30") == date("2026-08-01T15:30:00Z"))
        #expect(Parsing.date("0001-01-01T00:00:00Z") == nil)
        #expect(Parsing.date("yesterday, around nine") == nil)
        #expect(Parsing.size("1.23MB") == 1_230_000)
        #expect(Parsing.size("5kB") == 5000)
        #expect(Parsing.size("N/A") == nil)
    }
}
