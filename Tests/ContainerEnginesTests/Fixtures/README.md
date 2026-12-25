Where the saved output comes from. All names, IDs and dates are made up.

- `docker/`: printed by the real `docker` command 29.9.3 (2026-12-25), connected to a small
  stand-in for the Docker daemon (API 1.51) that answered with made-up data.
  `version-not-running.json` is what it prints when nothing listens.
- `podman/`: written by hand from Podman's source code, `main` on 2026-12-25. Not yet checked
  against a real Podman. `df.json` is what versions after 6.2 print; older ones refuse.
- Apple's `container`: built by the test itself, in the shape `container` 1.7.1 prints.
