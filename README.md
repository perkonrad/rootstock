# Rootstock

A small Git client for looking after repositories on your own computer, made with Godot 4.
It uses the `git` you already have installed.

## Build it

| System | Command | Result |
| --- | --- | --- |
| Mac (Apple silicon and Intel) | `./build-mac.sh` | `build/Rootstock.app` |
| Linux (x86_64 and arm64) | `./build-linux.sh` | `build/rootstock-linux-*.tar.gz` |

Both need Godot 4.7 with its export templates, and the
Mac app has to be built on a Mac. Rootstock itself needs `git` to be installed.

On Linux, unpack the archive and run `./rootstock`, or `./install.sh` to add it to your
applications menu. It installs into `~/.local` and needs no administrator rights.

The Mac app isn't notarised by Apple. On the Mac that built it, it opens normally. On another Mac,
allow it once under System Settings > Privacy & Security.

To run from source: `godot --path . -- /path/to/project`

## Light, dark and colours

View > Appearance follows the system, or stays light or dark. The ◐ button switches quickly.
View > Color Scheme has ten schemes that work in both. They come from Innoscope, which chose them
from Figma's public lists. Text colours are adjusted so they stay readable.

## Layout

- `src/` runs Git and holds the logic. No interface code.
- `ui/` is the interface.
- `tests/run.sh` checks the Git logic in throwaway repositories.
- `tests/tour.sh shots` drives the real app through each screen and saves pictures.

[SPEC.md](SPEC.md) covers scope, safety rules and how shared submodules work.
