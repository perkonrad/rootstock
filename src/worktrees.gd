extends RefCounted
## Top-level worktrees, and submodules that share one local copy between them.
##
## Git normally clones a submodule again for every worktree of the parent project. Here the
## first copy, in <common git dir>/modules/<name>, is the only one. Every other checkout of
## that submodule is a linked worktree of it.

const Git := preload("res://src/git_runner.gd")
const Repo := preload("res://src/git_repo.gd")


static func at(dir: String) -> Repo:
	var r := Repo.new()
	return r if r.open(dir).ok else null


static func common_dir(dir: String) -> String:
	return Git.run(dir, ["rev-parse", "--path-format=absolute", "--git-common-dir"]).out.trim_suffix("\n")


static func list(repo: Repo) -> Array:
	var out := []
	for t: String in Git.split_nul(repo.git(["worktree", "list", "--porcelain", "-z"]).bytes):
		var value := t.substr(t.find(" ") + 1)
		match t.get_slice(" ", 0):
			"worktree": out.append({"path": value, "oid": "", "branch": "", "missing": false, "locked": false,
				"bare": false, "primary": out.is_empty(), "current": value == repo.path, "changes": 0, "subs": []})
			"HEAD": out[-1].oid = value
			"branch": out[-1].branch = value.trim_prefix("refs/heads/")
			"prunable": out[-1].missing = true
			"locked": out[-1].locked = true
			"bare": out[-1].bare = true
	return out


static func overview(repo: Repo) -> Dictionary:
	var common := common_dir(repo.path)
	var trees := list(repo).filter(func(t): return not t.bare)
	var stores := {}
	for t in trees:
		if t.missing or not DirAccess.dir_exists_absolute(t.path):
			t.missing = true
			continue
		var st := Git.run(t.path, ["status", "--porcelain", "-z", "--untracked-files=all", "--ignore-submodules=none", "--no-renames"])
		t.changes = Git.split_nul(st.bytes).size()
		for s in submodules(t.path):
			_inspect(common, t.path, s)
			t.subs.append(s)
			if not stores.has(s.name):
				stores[s.name] = {"name": s.name, "url": s.url, "path": store_path(common, s.name),
					"exists": is_store(common, s.name), "shared": 0, "separate": 0}
			if s.state in ["first", "shared"]:
				stores[s.name].shared += 1
			elif s.state == "separate":
				stores[s.name].separate += 1
		if t.oid != trees[0].oid and t != trees[0]:
			var n: PackedStringArray = repo.git(["rev-list", "--left-right", "--count", t.oid + "..." + trees[0].oid, "--"]
				).out.strip_edges().split("\t")
			if n.size() == 2:
				t["ahead"] = n[0].to_int()
				t["behind"] = n[1].to_int()
	return {"ok": true, "err": "", "trees": trees, "stores": stores.values(), "shared": shared_mode(repo)}


## Submodules recorded in one worktree: { name, path, url, recorded }.
static func submodules(tree: String) -> Array:
	if not FileAccess.file_exists(tree.path_join(".gitmodules")):
		return []
	var by_name := {}
	for t: String in Git.split_nul(Git.run(tree, ["config", "-f", ".gitmodules", "-z", "--get-regexp",
			"^submodule\\..*\\.(path|url)$"]).bytes):
		var key := t.get_slice("\n", 0)
		var name := key.substr(10, key.rfind(".") - 10)
		if not by_name.has(name):
			by_name[name] = {"name": name, "path": "", "url": "", "recorded": ""}
		by_name[name][key.substr(key.rfind(".") + 1)] = t.substr(t.find("\n") + 1)
	var out := []
	for s in by_name.values():
		if not is_safe(tree, s.name, s.path):
			continue
		var line := Git.run(tree, ["ls-files", "-s", "-z", "--", s.path])
		var first := Git.split_nul(line.bytes)
		if first.size() == 1 and first[0].begins_with("160000 "):
			s.recorded = first[0].get_slice(" ", 1)
			out.append(s)
	return out


## .gitmodules comes from the project, so names and paths must not lead outside it.
static func is_safe(tree: String, name: String, path: String) -> bool:
	for text in [name, path]:
		if text == "" or text.begins_with("-") or text.begins_with("/") or "\\" in text or ":" in text.left(3):
			return false
		for part in text.split("/"):
			if part in ["", ".", ".."] or part.to_lower() == ".git":
				return false
	var so_far := tree
	for part in path.split("/"):
		var dir := DirAccess.open(so_far)
		if dir == null:
			break
		if dir.is_link(part):
			return false
		so_far = so_far.path_join(part)
	return true


static func store_path(common: String, name: String) -> String:
	return common.path_join("modules").path_join(name)


static func is_store(common: String, name: String) -> bool:
	return FileAccess.file_exists(store_path(common, name).path_join("HEAD"))


## Adds state: "absent", "first" (the one real copy), "shared" (a worktree of it) or "separate".
static func _inspect(common: String, tree: String, s: Dictionary) -> void:
	var full := tree.path_join(s.path)
	s.merge({"state": "absent", "head": "", "changes": 0, "branch": ""})
	var dot := full.path_join(".git")
	if not (FileAccess.file_exists(dot) or DirAccess.dir_exists_absolute(dot)):
		return
	s.head = Git.run(full, ["rev-parse", "--verify", "--quiet", "HEAD"]).out.strip_edges()
	s.branch = Git.run(full, ["symbolic-ref", "--quiet", "--short", "HEAD"]).out.strip_edges()
	s.changes = Git.split_nul(Git.run(full, ["status", "--porcelain", "-z"]).bytes).size()
	if common_dir(full) != store_path(common, s.name):
		s.state = "separate"
	else:
		var own: String = Git.run(full, ["rev-parse", "--absolute-git-dir"]).out.trim_suffix("\n")
		s.state = "first" if own == store_path(common, s.name) else "shared"


static func _has_commit(git_dir: String, oid: String) -> bool:
	return Git.run(git_dir, ["cat-file", "-e", oid + "^{commit}"]).ok


## The address Git would use, with relative addresses resolved. Nothing is contacted.
static func resolved_url(tree: String, s: Dictionary) -> String:
	Git.run(tree, ["submodule", "init", "--", s.path])
	var r := Git.run(tree, ["config", "--get", "submodule.%s.url" % s.name])
	return r.out.trim_suffix("\n")


## Uses the network, after asking. It makes the single shared copy.
static func download_first(repo: Repo, name: String) -> Dictionary:
	var common := common_dir(repo.path)
	if is_store(common, name):
		return Repo.bad("%s already has a local copy." % name)
	var primary: String = list(repo)[0].path
	for s in submodules(primary):
		if s.name == name:
			var url := resolved_url(primary, s)
			if url == "" or url.begins_with("-"):
				return Repo.bad("%s has no usable address." % name)
			var store := store_path(common, name)
			DirAccess.make_dir_recursive_absolute(store.get_base_dir())
			var full: String = primary.path_join(s.path)
			var r := Git.run(primary, ["clone", "--no-checkout", "--separate-git-dir", store, "--", url, full])
			if not r.ok:
				return r
			return _checkout(full, s.recorded)
	return Repo.bad("The main worktree doesn't list %s. Switch it to a branch that does, then try again." % name)


static func _checkout(full: String, oid: String) -> Dictionary:
	if not _has_commit(full, oid):
		return Repo.bad("Commit %s isn't in the local copy yet. Open %s in its own window and choose Fetch; every worktree will then have it." % [oid.left(10), full])
	return Git.run(full, ["checkout", "--quiet", "--detach", oid])


## Fills in every missing submodule of one worktree from the shared copies, offline.
static func set_up(repo: Repo, tree: String) -> Dictionary:
	var common := common_dir(repo.path)
	var primary: String = list(repo)[0].path
	var done := 0
	var need := []
	for s in submodules(tree):
		_inspect(common, tree, s)
		if s.state != "absent":
			continue
		if not is_store(common, s.name):
			need.append(s.name)
			continue
		var r := _add(common, primary, tree, s, s.recorded)
		if not r.ok:
			return r
		done += 1
	if not need.is_empty():
		return {"ok": true, "err": "", "out": "Set up %d. Not on this computer yet: %s." % [done, ", ".join(need)]}
	return Repo.good("" if done == 0 else "Set up %d %s from the shared copy.%s" % [done,
		"submodule" if done == 1 else "submodules", recursion_warning(repo)])


static func _add(common: String, primary: String, tree: String, s: Dictionary, oid: String) -> Dictionary:
	var store := store_path(common, s.name)
	var full := tree.path_join(s.path)
	if not _has_commit(store, oid):
		return Repo.bad("%s needs commit %s, which isn't in the shared copy yet. Open any checkout of it in its own window and choose Fetch." % [s.name, oid.left(10)])
	Git.run(tree, ["submodule", "init", "--", s.path])
	if tree == primary:
		return Git.run(tree, ["submodule", "update", "--no-fetch", "--", s.path])
	var ready := _protect(common, primary, s.name)
	if not ready.ok:
		return ready
	Git.run(store, ["worktree", "prune"])
	var r := Git.run(store, ["worktree", "add", "--quiet", "--detach", full, oid])
	if r.ok:
		r = _protect(common, primary, s.name)
		_link_expected(tree, s.name, full)
	return r


static func _config_set(file: String, key: String, value: String) -> bool:
	return Git.run(file.get_base_dir(), ["config", "-f", file, key, value]).ok


static func _config_get(file: String, key: String) -> String:
	return Git.run(file.get_base_dir(), ["config", "-f", file, "--get", key]).out.trim_suffix("\n")


## Gives every checkout of the shared copy its own core.worktree. Without this, a plain
## "git submodule update" in one checkout redirects all the others to its folder.
static func _protect(common: String, primary: String, name: String) -> Dictionary:
	var store := store_path(common, name)
	var config := store.path_join("config")
	var ok := _config_set(config, "extensions.worktreeConfig", "true")
	for s in submodules(primary):
		if s.name == name:
			var expected: String = primary.path_join(s.path)
			var value := _config_get(config, "core.worktree")
			if value == "" or store.path_join(value).simplify_path() != expected:
				value = expected
			if _config_get(store.path_join("config.worktree"), "core.worktree") == "":
				ok = ok and _config_set(store.path_join("config.worktree"), "core.worktree", value)
	if _config_get(config, "core.worktree") != "":
		ok = ok and Git.run(store.get_base_dir(), ["config", "-f", config, "--unset-all", "core.worktree"]).ok
	var links := store.path_join("worktrees")
	for d in (DirAccess.get_directories_at(links) if DirAccess.dir_exists_absolute(links) else PackedStringArray()):
		var own := links.path_join(d)
		var folder := FileAccess.get_file_as_string(own.path_join("gitdir")).strip_edges().trim_suffix("/.git")
		if folder.is_absolute_path():
			ok = ok and _config_set(own.path_join("config.worktree"), "core.worktree", folder)
	return Repo.good() if ok else Repo.bad("The shared copy of %s could not be prepared. Nothing was checked out." % name)


## Git looks for a submodule's data inside the worktree's own folder, so leave a link there.
static func _link_expected(tree: String, name: String, full: String) -> void:
	var own: String = Git.run(full, ["rev-parse", "--absolute-git-dir"]).out.trim_suffix("\n")
	var spot: String = Git.run(tree, ["rev-parse", "--absolute-git-dir"]).out.trim_suffix("\n"
		).path_join("modules").path_join(name)
	DirAccess.make_dir_recursive_absolute(spot.get_base_dir())
	var dir := DirAccess.open(spot.get_base_dir())
	if dir.is_link(spot):
		dir.remove(spot)
	if not dir.dir_exists(spot):
		dir.create_link(own, spot)


static func recursion_warning(repo: Repo) -> String:
	# Read without the app's own override.
	var out := []
	OS.execute(Git.locate(), ["-C", repo.path, "config", "--get", "--bool", "submodule.recurse"], out)
	return " Your Git setting submodule.recurse is on. Git can't combine that with shared submodules, so turn it off for this project before switching branches in a terminal." if "true" in out[0] else ""


## Replaces a separate clone with a worktree of the shared copy. Its branches are kept in the
## shared copy under refs/rootstock/adopted/, and the old folder goes to the Trash.
static func share(repo: Repo, tree: String, name: String) -> Dictionary:
	var common := common_dir(repo.path)
	var primary: String = list(repo)[0].path
	var store := store_path(common, name)
	for s in submodules(tree):
		if s.name != name:
			continue
		_inspect(common, tree, s)
		if s.state != "separate":
			return Repo.good("%s is already shared here." % name)
		var full: String = tree.path_join(s.path)
		if tree == primary:
			if is_store(common, name):
				return Repo.bad("The main worktree has its own copy of %s beside the shared one. Resolve that by hand." % name)
			return Git.run(tree, ["submodule", "absorbgitdirs", "--", s.path])
		if not is_store(common, name):
			return Repo.bad("Set up %s in the main worktree first, so there is a copy to share." % name)
		var dirty := Git.split_nul(Git.run(full, ["status", "--porcelain", "-z", "--ignored"]).bytes).size()
		if dirty > 0:
			return Repo.bad("%s has %d uncommitted, untracked or ignored files here. Commit or move them first." % [s.path, dirty])
		var old_git := common_dir(full)
		if list_count(old_git) > 1:
			return Repo.bad("This copy of %s has worktrees of its own, so it was left alone." % name)
		var keep := "refs/rootstock/adopted/%d" % Time.get_ticks_usec()
		var f := Git.run(store, ["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", old_git,
			"+refs/*:%s/*" % keep, "+HEAD:%s/HEAD" % keep])
		if not f.ok:
			return f
		var aside := full + ".rootstock-old"
		if DirAccess.dir_exists_absolute(aside) or DirAccess.rename_absolute(full, aside) != OK:
			return Repo.bad("Could not move the old copy of %s aside. Nothing was changed." % name)
		var r := _add(common, primary, tree, s, s.head)
		if not r.ok:
			DirAccess.rename_absolute(aside, full)
			return r
		var leftovers := []
		for old in ([aside] if old_git.begins_with(full + "/") else [aside, old_git]):
			if repo.trash.call(old) != OK:
				leftovers.append(old)
		_link_expected(tree, name, full)
		return Repo.good("%s now uses the shared copy." % name + ("" if leftovers.is_empty()
			else " These could not be moved to the Trash: " + ", ".join(leftovers)))
	return Repo.bad("%s isn't listed in that worktree." % name)


static func list_count(dir: String) -> int:
	return Git.run(dir, ["worktree", "list", "--porcelain"]).out.count("worktree ")


## Moves each clean submodule to the commit its parent records.
static func match_recorded(repo: Repo, tree: String) -> Dictionary:
	var common := common_dir(repo.path)
	var moved := 0
	var skipped := []
	for s in submodules(tree):
		_inspect(common, tree, s)
		if s.state == "absent" or s.head == s.recorded:
			continue
		if s.changes > 0:
			skipped.append(s.path)
			continue
		var sub := at(tree.path_join(s.path))
		var k := sub._save_ref("submodule-position", "HEAD")
		if not k.ok:
			return k
		var r := _checkout(sub.path, s.recorded)
		if not r.ok:
			return r
		moved += 1
	return Repo.good("Moved %d submodules." % moved + ("" if skipped.is_empty()
		else " Skipped because of uncommitted changes: " + ", ".join(skipped)))


# --- Worktrees ---------------------------------------------------------------

static func add(repo: Repo, folder: String, branch: String, start: String) -> Dictionary:
	if DirAccess.dir_exists_absolute(folder) or FileAccess.file_exists(folder):
		return Repo.bad("%s already exists. Choose another folder." % folder)
	var exists: bool = repo.git(["show-ref", "--verify", "--quiet", "refs/heads/" + branch]).ok
	if not exists:
		var c := repo.check_name(branch)
		if not c.ok:
			return c
	var r := repo.git(["worktree", "add", "--quiet", folder, branch] if exists
		else ["worktree", "add", "--quiet", "--no-track", "-b", branch, folder, start])
	return set_up(repo, at(folder).path) if r.ok and shared_mode(repo) else r


# --- Shared submodule mode ---------------------------------------------------

## Off unless switched on for this project. Stored in the project's own Git config.
static func shared_mode(repo: Repo) -> bool:
	return repo.git(["config", "--local", "--get", "--bool", "rootstock.sharedSubmodules"]).out.strip_edges() == "true"


## Turning it on fills in missing checkouts. Turning it off changes nothing on disk.
static func set_shared_mode(repo: Repo, on: bool) -> Dictionary:
	var r := repo.git(["config", "--local", "rootstock.sharedSubmodules", "true" if on else "false"])
	if not r.ok or not on:
		return r
	var notes := []
	for t in list(repo):
		if not t.missing and not t.bare and DirAccess.dir_exists_absolute(t.path):
			r = set_up(repo, t.path)
			if not r.ok:
				notes.append(r.err)
			elif r.out != "":
				notes.append("%s: %s" % [t.path.get_file(), r.out])
	return Repo.good("Shared submodules are on. " + " ".join(notes))


static func share_all(repo: Repo) -> Dictionary:
	var done := 0
	var problems := []
	for t in overview(repo).trees:
		for s in t.subs:
			if s.state == "separate":
				var r := share(repo, t.path, s.name)
				if r.ok:
					done += 1
				else:
					problems.append(r.err)
	return Repo.good("Every clone is shared now. Replaced: %d." % done) if problems.is_empty() else Repo.bad("Replaced %d. Left alone:\n%s" % [done, "\n".join(problems)])


## Removes a clean worktree. The branch stays.
static func remove(repo: Repo, tree: String) -> Dictionary:
	var info := {}
	var o := overview(repo)
	for t in o.trees:
		if t.path == tree:
			info = t
	if info.is_empty():
		return Repo.bad("That worktree is no longer listed.")
	if info.primary:
		return Repo.bad("The main worktree holds the repository itself and can't be removed.")
	if info.missing:
		return repo.git(["worktree", "prune"])
	if info.locked:
		return Repo.bad("This worktree is locked. Run \"git worktree unlock\" first.")
	for s in info.subs:
		if s.state == "separate":
			return Repo.bad("%s has its own separate copy here, which may hold unique commits. Share it first." % s.path)
		if s.changes > 0:
			return Repo.bad("Submodule %s has uncommitted changes." % s.path)
	if info.changes > 0 and not _only_moved_pointers(info):
		return Repo.bad("This worktree has uncommitted changes. Commit, move or discard them first.")
	var wt := at(tree)
	var k := wt._save_ref("removed-worktree", "HEAD")
	if not k.ok:
		return k
	for s in info.subs:
		if s.state == "shared":
			var sub := at(tree.path_join(s.path))
			var kept := sub._save_ref("removed-worktree", "HEAD")
			if not kept.ok:
				return kept
			var r := Git.run(store_path(common_dir(repo.path), s.name), ["worktree", "remove", sub.path])
			if not r.ok:
				return r
			DirAccess.make_dir_recursive_absolute(tree.path_join(s.path))
	# Git refuses any worktree that lists submodules, so --force is needed after the checks above.
	return repo.git(["worktree", "remove"] + ([] if info.subs.is_empty() else ["--force"]) + [tree])


static func _only_moved_pointers(info: Dictionary) -> bool:
	var paths: Array = info.subs.map(func(s): return s.path)
	for t: String in Git.split_nul(Git.run(info.path, ["status", "--porcelain", "-z", "--untracked-files=all", "--no-renames"]).bytes):
		if t.left(2) != " M" or t.substr(3) not in paths:
			return false
	return true


static func compare(repo: Repo, a: String, b: String) -> Dictionary:
	var out := []
	var t := Git.split_nul(repo.git(["diff", "--name-status", "--no-renames", "-z", a, b, "--"]).bytes)
	for i in range(0, t.size() - 1, 2):
		out.append({"code": t[i].left(1), "path": t[i + 1], "old": ""})
	var n: PackedStringArray = repo.git(["rev-list", "--left-right", "--count", "%s...%s" % [a, b], "--"]).out.strip_edges().split("\t")
	return {"ok": true, "files": out, "only_a": n[0].to_int(), "only_b": n[1].to_int() if n.size() > 1 else 0}


static func compare_diff(repo: Repo, a: String, b: String, file: String) -> Dictionary:
	return Repo.parse_diff(repo.git(["diff"] + Repo.DIFF + ["--no-renames", a, b, "--", file]).bytes)


## Carries uncommitted work, including new files, from one worktree to another.
static func carry(from_path: String, to_path: String, move: bool) -> Dictionary:
	var from := at(from_path)
	var to := at(to_path)
	if from == null or to == null:
		return Repo.bad("One of the worktrees could not be opened.")
	var st := from.status()
	if not st.conflicts.is_empty() or not to.status().conflicts.is_empty():
		return Repo.bad("Finish resolving conflicts in both worktrees first.")
	if st.staged.is_empty() and st.unstaged.is_empty():
		return Repo.bad("There are no uncommitted changes to carry over.")
	var fresh: Array = st.unstaged.filter(func(f): return f.code == "?")
	for f in fresh:
		var target := to.path.path_join(f.path)
		if FileAccess.file_exists(target) or DirAccess.dir_exists_absolute(target):
			return Repo.bad("%s already exists in the other worktree. Nothing was changed." % f.path)
	var keep_from := from.save_snapshot("before-carry")
	var keep_to := to.save_snapshot("before-carry")
	if not (keep_from.ok and keep_to.ok):
		return keep_to if keep_from.ok else keep_from
	var oid: String = from.git(["stash", "create", "Carried changes"]).out.strip_edges()
	if oid != "":
		var r := to.apply_snapshot(oid)
		if not r.ok:
			return r
		if r.conflicted:
			r["out"] = "The changes were copied but overlap. The originals are still in place."
			return r
	for f in fresh:
		var target := to.path.path_join(f.path)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		if DirAccess.copy_absolute(from.path.path_join(f.path), target) != OK:
			return Repo.bad("Could not copy %s. The originals are still in place." % f.path)
	if move:
		if oid != "":
			var r := from.git(["reset", "--quiet", "--hard", "HEAD"])
			if not r.ok:
				return r
		for f in fresh:
			if from.trash.call(from.path.path_join(f.path)) != OK:
				return Repo.bad("Copied everything, but could not clear %s from the first worktree." % f.path)
	return Repo.good("Changes %s." % ("moved" if move else "copied"))
