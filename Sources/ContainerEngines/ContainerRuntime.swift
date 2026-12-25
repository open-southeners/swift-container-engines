/// A program that runs containers and keeps their images, volumes and caches.
public enum ContainerRuntime: String, Sendable, CaseIterable, Codable {
    case docker
    case podman
    /// Apple's `container`.
    case appleContainer = "apple-container"

    /// The command that talks to it.
    public var tool: String {
        switch self {
        case .docker: "docker"
        case .podman: "podman"
        case .appleContainer: "container"
        }
    }
}
