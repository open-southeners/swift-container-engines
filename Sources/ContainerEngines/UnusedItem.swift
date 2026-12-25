import Foundation

/// A container, image or volume that can be removed on its own.
public struct UnusedItem: Sendable, Equatable, Hashable, Identifiable {
    /// In the order they have to be removed.
    public enum Kind: Int, Sendable, CaseIterable, Comparable {
        case container, volume, image

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public struct ID: Sendable, Hashable {
        public let kind: Kind
        public let value: String

        public init(_ kind: Kind, _ value: String) {
            self.kind = kind
            self.value = value
        }
    }

    public let id: ID
    /// What to call it: the container's or volume's name, the image's names.
    public let names: [String]
    public let size: Int64?
    public let lastUsed: Date?
    /// Worthless whatever its age: a dangling image.
    public let isLeftover: Bool
    /// Containers that must be removed first, because they still use it.
    public let requires: Set<String>

    public var kind: Kind { id.kind }
}

extension EngineInventory {
    /// Everything nothing uses, in removal order: stopped containers, volumes
    /// that no container (or only stopped ones, see `requires`) mounts, and
    /// images no container uses, stopped or not.
    public func unusedItems() -> [UnusedItem] {
        let stopped = containers.filter { $0.isStopped && !$0.isManaged }
        let removable = Set(stopped.map(\.id))
        return stopped.map {
            UnusedItem(
                id: .init(.container, $0.id), names: [$0.name], size: $0.size, lastUsed: $0.lastUsed,
                isLeftover: false, requires: []
            )
        } + volumes.filter { !$0.hasUnknownUsers && $0.usedBy.isSubset(of: removable) }.map {
            UnusedItem(
                id: .init(.volume, $0.name), names: [$0.name], size: $0.size, lastUsed: nil,
                isLeftover: false, requires: $0.usedBy
            )
        } + images.filter { !$0.isInUse }.map {
            UnusedItem(
                id: .init(.image, $0.id), names: $0.names, size: $0.size, lastUsed: $0.lastUsed,
                isLeftover: $0.isDangling, requires: []
            )
        }
    }
}
