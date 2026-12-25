import Foundation

public struct EngineContainer: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// The image as the user named it when creating the container.
    public let image: String
    /// Anything but a known stopped state counts as active.
    public let isStopped: Bool
    /// Named and anonymous volumes it mounts, by name.
    public let volumes: [String]
    /// Space only this container takes, without its image.
    public let size: Int64?
    /// When it stopped, or was created if it never ran.
    public let lastUsed: Date?
    /// Runs image builds for the runtime and holds their cache.
    public let isBuilder: Bool
    /// Belongs to the runtime (a pod's infra container) and can't be removed alone.
    public let isManaged: Bool

    public init(
        id: String, name: String, image: String, isStopped: Bool, volumes: [String] = [], size: Int64? = nil,
        lastUsed: Date? = nil, isBuilder: Bool = false, isManaged: Bool = false
    ) {
        self.id = id
        self.name = name
        self.image = image
        self.isStopped = isStopped
        self.volumes = volumes
        self.size = size
        self.lastUsed = lastUsed
        self.isBuilder = isBuilder
        self.isManaged = isManaged
    }
}

public struct EngineImage: Sendable, Equatable, Identifiable {
    public let id: String
    /// Its tags, or the digests it was pulled by when it has none. Empty for a
    /// dangling image.
    public let names: [String]
    /// Space removing it frees: only what no other image shares, unless
    /// `sizeIncludesShared`.
    public let size: Int64?
    /// The runtime only gives the whole size, so `size` can be too high.
    public let sizeIncludesShared: Bool
    /// When it was pulled, built or tagged here. Not when it was built upstream.
    public let lastUsed: Date?
    /// A container uses it, running or stopped.
    public let isInUse: Bool

    public init(
        id: String, names: [String], size: Int64? = nil, sizeIncludesShared: Bool = false, lastUsed: Date? = nil,
        isInUse: Bool
    ) {
        self.id = id
        self.names = names
        self.size = size
        self.sizeIncludesShared = sizeIncludesShared
        self.lastUsed = lastUsed
        self.isInUse = isInUse
    }

    /// Left over from a build or pull, with nothing to call it by.
    public var isDangling: Bool { names.isEmpty }
}

public struct EngineVolume: Sendable, Equatable, Identifiable {
    public let name: String
    public let size: Int64?
    public let created: Date?
    /// IDs of the containers that mount it, stopped ones included.
    public let usedBy: Set<String>
    /// The runtime counts users that aren't among the containers it listed, so
    /// the volume can't be called unused.
    public let hasUnknownUsers: Bool

    public var id: String { name }

    public init(
        name: String, size: Int64? = nil, created: Date? = nil, usedBy: Set<String> = [], hasUnknownUsers: Bool = false
    ) {
        self.name = name
        self.size = size
        self.created = created
        self.usedBy = usedBy
        self.hasUnknownUsers = hasUnknownUsers
    }
}

/// One record of a builder's cache. Records depend on each other, so they are
/// only removed together, by age (see `CleanupSelection`).
public struct BuildCacheRecord: Sendable, Equatable, Identifiable {
    public let id: String
    public let size: Int64?
    public let lastUsed: Date?
    public let isInUse: Bool
    /// Also part of an image, so removing it frees nothing.
    public let isShared: Bool

    public init(id: String, size: Int64? = nil, lastUsed: Date? = nil, isInUse: Bool = false, isShared: Bool = false) {
        self.id = id
        self.size = size
        self.lastUsed = lastUsed
        self.isInUse = isInUse
        self.isShared = isShared
    }
}

/// What a runtime holds at one moment.
public struct EngineInventory: Sendable, Equatable {
    public let runtime: ContainerRuntime
    public let containers: [EngineContainer]
    public let images: [EngineImage]
    public let volumes: [EngineVolume]
    public let buildCache: [BuildCacheRecord]

    public init(
        runtime: ContainerRuntime, containers: [EngineContainer] = [], images: [EngineImage] = [],
        volumes: [EngineVolume] = [], buildCache: [BuildCacheRecord] = []
    ) {
        self.runtime = runtime
        self.containers = containers
        self.images = images
        self.volumes = volumes
        self.buildCache = buildCache
    }
}

public enum EngineStatus: Sendable, Equatable {
    case notInstalled
    /// Installed, but its daemon or virtual machine is off.
    case notRunning
    /// It answered with an error or in a form this package doesn't know. The
    /// text is technical, for a log or a details view.
    case notUnderstood(String)
    case ready(EngineInventory)

    public var inventory: EngineInventory? {
        if case .ready(let inventory) = self { inventory } else { nil }
    }
}
