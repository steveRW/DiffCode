# Native hosting preparation

This branch prepares the existing macOS DifKit implementation for an
in-process AppKit host. It does not add a new application feature or replace
the standalone app.

The first stage exposes a dynamic library product (DiffCodeNative), factors
menu construction away from installation, gives the existing Undo/Redo
actions explicit targets, and routes app-owned operations through the
existing retained application owner rather than assuming NSApp.delegate.
Standalone startup still installs its own menu and delegate; neither
standalone executable is removed.

Build both `swift build --product Dif --jobs 4` and
`swift build --product DiffCodeNative --jobs 4`, then run `swift test --jobs 4`.
A linked dylib alone is NOT a qualified native module. No external host should
load/activate it yet. The next stage needs an explicit principal-class
contract, isolated preferences and storage, scoped window appearance and
event monitors, safe quit confirmation/retry, and explicit handling of
standalone system integrations (updater, command-line helper and services,
language restart). Do not install a different process delegate, mutate the
host's global appearance, migrate standalone preferences, or start an
updater in hosted mode. No feature changes, upstream merge, or standalone
installation are intended in this work.
