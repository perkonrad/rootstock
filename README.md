# Rootstock

A small Git client for looking after repositories on your own computer, made with Godot 4.
It uses the `git` you already have installed.

## Start it

    godot --path .

Add a folder to open it directly: `godot --path . -- /path/to/project`

## Layout

- `src/` runs Git and holds the logic. No interface code.
- `ui/` is the interface.
- `tests/run.sh` checks the Git logic in throwaway repositories.
- `tests/tour.sh shots` drives the real app through each screen and saves pictures.

[SPEC.md](SPEC.md) covers scope, safety rules and how shared submodules work.
