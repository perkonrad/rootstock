# Rootstock: functional spec

A small desktop Git client for looking after repositories on your own computer.

## Provenance

Written from a plain-language description of how visual Git clients behave, taken from
public help pages. No source code, binaries, icons, artwork or wording from any existing
client was used. The name, layout, colours and code are original. All Git behaviour comes
from the installed `git` command.

## In scope

| Area | Behaviour |
| --- | --- |
| Open | Open a folder, create a repository, reopen recent ones |
| History | Commit graph for all branches, commit details, per-file diffs |
| Changes | Stage and unstage files or hunks, discard, commit, amend, undo last commit |
| Refs | Create, switch, rename and delete branches; create and delete tags |
| Combine | Merge, rebase, cherry-pick, revert, reset |
| Conflicts | Three-way view with the common ancestor, choose or edit, save, continue or abort |
| Stash | Save (including untracked files), apply, pop, drop |
| Worktrees | Map of every worktree. Open each in its own window; compare, merge, copy or move changes between them; create and remove |
| Shared submodules | Optional mode: one local copy per submodule, checked out as a worktree wherever it is needed |
| Colours | System, light or dark appearance, with ten colour schemes |
| Interface size | Follows the screen, adjustable from 80% to 250%, applied to every window |
| Remotes | Fetch from every remote; push the current branch, publishing it if it is new. Never forces |
| Upkeep | Health report, tidy, verify, large-file finder, merged-branch cleanup, backup to file |
| Recovery | Reflog, safety snapshots, unreachable commits; restore any of them as a branch |

## Out of scope

One-step pull, force push, deleting remote branches, pushing tags, accounts, hosting services, pull requests, issue trackers, AI, LFS
management, interactive rebase, submodules inside submodules.

## Safety rules

1. The app goes online only when you choose Fetch, Push, or "Download Once" for a submodule that
   isn't on this computer yet. Publishing a new branch and downloading ask first. Push never
   forces. Sign-in uses what Git already has; the app never asks for or stores a password.
2. Discarding, hard reset, dropping a stash and deleting a branch first save a snapshot under
   `refs/rootstock/`. If the snapshot fails, the action does not run.
3. Discarded untracked files go to the system Trash.
4. Git never runs automatic garbage collection because of this app. Tidy runs only on request
   and uses Git's normal grace periods.
5. File names and branch names are always passed as arguments, never through a shell.
6. Files that are binary or not valid UTF-8 are never rewritten by the conflict editor; you can
   only take one side whole.

## Fitting in on a Mac

From Apple's Human Interface Guidelines for macOS:

- Every command is in the system menu bar, in the usual order, with standard shortcuts.
  Commands that can't be used right now are dimmed. Right-click menus are native.
- System font, accent colour, and light or dark appearance, switching while the app runs.
- Window titles name the project, not the app. Window size, position and zoom are remembered.
- The toolbar holds only frequent actions. The sidebar can be hidden.
- No alert for something you can undo, such as deleting a stash or a merged branch. Alerts use
  verbs on their buttons and always offer Cancel.
- Closing or quitting waits for a running Git command.

Not followed: controls are drawn by Godot, so they don't have the system's glass material, and
VoiceOver support has not been checked.

## How shared submodules work

Git normally clones a submodule again for each worktree of the parent project. In shared mode the
copy in `.git/modules/<name>` of the main repository is the only one. Other checkouts are linked
worktrees of it, so a commit made in one is available in all of them at once.

Two details keep ordinary Git commands working beside the app:

- Each checkout has its own `core.worktree` (using Git's `extensions.worktreeConfig`). Without
  it, `git submodule update` in one worktree redirects the others.
- A link at `.git/worktrees/<tree>/modules/<name>` leads to the shared copy, because Git looks
  for it there.

Consequences:

- A submodule branch can be checked out in only one worktree at a time. New checkouts are detached.
- `git checkout --recurse-submodules` (or `submodule.recurse=true`) does not work in the extra
  worktrees. Git stops with an internal error and leaves an `index.lock` behind; delete that file
  to carry on. The app switches the option off for its own commands.
- Sharing an existing clone copies all its branches and commits first, under
  `refs/rootstock/adopted/`. Its stash list and private settings are not carried over; the old
  clone goes to the Trash.
