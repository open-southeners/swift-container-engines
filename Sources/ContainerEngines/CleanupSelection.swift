import Foundation

/// A command to run with the runtime's tool.
public struct EngineCommand: Sendable, Equatable {
    public let runtime: ContainerRuntime
    public let arguments: [String]
    /// The item it removes; `nil` for the build cache.
    public let item: UnusedItem.ID?
}

/// What to remove from one runtime: chosen items, and optionally its build cache.
///
/// Names and tags can point to something else by the time a cleanup runs, so
/// read the inventory again first and pass it to `current(in:)`.
public struct CleanupSelection: Sendable, Equatable {
    public enum BuildCache: Sendable, Equatable {
        case keep
        /// Records not used since the date.
        case unused(since: Date)
        case all
    }

    public let runtime: ContainerRuntime
    public let items: [UnusedItem]
    public let buildCache: BuildCache
    private let cacheRecords: [BuildCacheRecord]

    /// Selects `chosen` from what `inventory` doesn't use. An item that needs a
    /// container removed first is dropped when that container isn't chosen.
    public init(_ chosen: Set<UnusedItem.ID>, buildCache: BuildCache = .keep, in inventory: EngineInventory) {
        runtime = inventory.runtime
        items = inventory.unusedItems().filter { item in
            chosen.contains(item.id) && item.requires.allSatisfy { chosen.contains(.init(.container, $0)) }
        }
        self.buildCache = buildCache
        cacheRecords = inventory.buildCache
    }

    /// Unused items last used before `date`, leftovers of any age, and the build
    /// cache not used since. Items with an unknown date are left out, and so are
    /// volumes: they hold data.
    public static func unused(since date: Date, in inventory: EngineInventory) -> CleanupSelection {
        let chosen = inventory.unusedItems().filter { item in
            item.kind != .volume && (item.isLeftover || item.lastUsed.map { $0 < date } == true)
        }
        return CleanupSelection(Set(chosen.map(\.id)), buildCache: .unused(since: date), in: inventory)
    }

    /// Everything unused except volumes.
    public static func everything(in inventory: EngineInventory) -> CleanupSelection {
        let chosen = inventory.unusedItems().filter { $0.kind != .volume }
        return CleanupSelection(Set(chosen.map(\.id)), buildCache: .all, in: inventory)
    }

    /// The same choice against a newer inventory: items that are gone, came into
    /// use, were used again, or whose names changed since are dropped.
    public func current(in inventory: EngineInventory) -> CleanupSelection {
        let listed = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let still = inventory.unusedItems().filter { item in
            guard let before = listed[item.id] else { return false }
            return Set(before.names) == Set(item.names) && before.lastUsed == item.lastUsed
        }
        return CleanupSelection(Set(still.map(\.id)), buildCache: buildCache, in: inventory)
    }

    /// Build cache records the selection removes. Ones shared with an image are
    /// left out, since they free nothing.
    public var selectedBuildCache: [BuildCacheRecord] {
        cacheRecords.filter { record in
            guard !record.isInUse, !record.isShared else { return false }
            return switch buildCache {
            case .keep: false
            case .all: true
            case .unused(let date): record.lastUsed.map { $0 < date } == true
            }
        }
    }

    /// Sum of the known sizes.
    public var size: Int64 {
        (items.map(\.size) + selectedBuildCache.map(\.size)).reduce(0) { $0 + ($1 ?? 0) }
    }

    /// Some size is unknown, so `size` is a lower bound.
    public var hasUnknownSizes: Bool {
        items.contains { $0.size == nil } || selectedBuildCache.contains { $0.size == nil }
    }

    /// The commands that remove the selection, in order. None forces a removal:
    /// the runtime refuses an item that came into use since it was listed.
    public func commands(now: Date = Date()) -> [EngineCommand] {
        var commands = items.map { item in
            EngineCommand(runtime: runtime, arguments: removal(of: item), item: item.id)
        }
        // Only when there is something to remove. `--force` just skips the
        // question a prune asks; records in use are always kept.
        if !selectedBuildCache.isEmpty {
            var arguments = ["builder", "prune", "--all", "--force"]
            if case .unused(let date) = buildCache {
                // An age, not a timestamp: buildx, which can stand behind
                // `docker builder`, only takes durations.
                arguments += ["--filter", "until=\(max(0, Int(now.timeIntervalSince(date))))s"]
            }
            commands.append(EngineCommand(runtime: runtime, arguments: arguments, item: nil))
        }
        return commands
    }

    private func removal(of item: UnusedItem) -> [String] {
        let delete = runtime == .appleContainer ? "delete" : "rm"
        switch item.kind {
        case .container:
            return runtime == .appleContainer ? [delete, item.id.value] : ["container", delete, item.id.value]
        case .volume:
            return ["volume", delete, item.id.value]
        case .image:
            // By name: an image with several tags can't be removed by ID without
            // forcing it.
            return ["image", delete] + (item.names.isEmpty ? [item.id.value] : item.names)
        }
    }
}
