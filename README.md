# ContainerEngines

A Swift package that lists what Docker, Podman and Apple's `container` hold, works out what
nothing uses, and gives the commands that remove only that. It needs Foundation alone, and runs
on macOS 15 or later and on Linux.

```swift
import ContainerEngines

let engine = ContainerEngine(runner: myRunner)          // your EngineCommandRunner
let status = await engine.status(of: .docker)           // .notInstalled, .notRunning, .notUnderstood or .ready
if let inventory = status.inventory {
    let selection = CleanupSelection.unused(since: .now - 30 * 86_400, in: inventory)
    print(selection.items.map(\.names), selection.size)
    // Later, right before cleaning: read again and keep only what is still unused.
    if let now = await engine.status(of: .docker).inventory {
        for command in selection.current(in: now).commands() { /* run command.arguments */ }
    }
}
```

## What counts as unused

- **Containers** that are stopped. A state the package doesn't know counts as active.
- **Images** no container uses, stopped ones included.
- **Volumes** no container mounts. One that only stopped containers mount can be removed along
  with them. No preset ever takes a volume: they hold data, so they have to be chosen by name.
- **Build cache** (Docker), removed as a whole or by age.

Reading changes nothing and never starts a daemon or virtual machine. Containers, images and
volumes are never removed by force, so the runtime refuses anything that came into use meanwhile.

## Limits per runtime

- **Docker:** sizes come rounded. An image's date is when it was last pulled or tagged here.
- **Podman:** no date for images, so the age preset only takes dangling ones. Versions up to 6.2
  give an image's whole size, shared layers included, and no volume sizes.
- **Apple's `container`:** sizes and dates come from its data folder. Its build cache is the disk
  of the `buildkit` container, which is marked as the builder.

An image pulled by digest (`mongo@sha256:…`) has no tag but isn't treated as dangling, since
someone asked for it by name. It goes by its date like any other.
