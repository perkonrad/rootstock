extends RefCounted
## Everything Rootstock knows how to do to one repository. Methods block, so the interface
## calls them from a worker thread.

const Git := preload("res://src/git_runner.gd")
const Layout := preload("res://src/graph_layout.gd")
const Conflict := preload("res://src/conflict_model.gd")
const SEP := "\u001f"
const SNAP := "refs/rootstock/"
# Git converts dates, because it knows whether summer time applied on that day.
const DATE := "--date=format-local:%Y-%m-%d %H:%M"

var path := ""
var git_dir := ""
var trash := _to_trash   # replaced in tests


static func _to_trash(p: String) -> int:
	var elsewhere := OS.get_environment("ROOTSTOCK_TRASH")   # keeps the demo tour out of the real Trash
	if elsewhere != "":
		return DirAccess.rename_absolute(p, elsewhere.path_join("%d-%s" % [Time.get_ticks_usec(), p.get_file()]))
	return OS.move_to_trash(p)


func git(args: Array) -> Dictionary:
	return Git.run(path, args)


static func good(message := "") -> Dictionary:
	return {"ok": true, "err": "", "out": message}


static func bad(message: String) -> Dictionary:
	return {"ok": false, "err": message, "out": ""}


# --- Opening -----------------------------------------------------------------

func open(dir: String) -> Dictionary:
	var r := Git.run(dir, ["rev-parse", "--show-toplevel"])
	if not r.ok:
		return bad(r.err if r.err != "" else "This folder is not a Git repository.")
	path = r.out.trim_suffix("\n").trim_suffix("\r")
	var g := git(["rev-parse", "--absolute-git-dir"])
	git_dir = g.out.trim_suffix("\n").trim_suffix("\r")
	return good()


func create(dir: String) -> Dictionary:
	var r := Git.run(dir, ["init"])
	return open(dir) if r.ok else r


# --- Reading -----------------------------------------------------------------

func snapshot(limit := 2000) -> Dictionary:
	var st := status()
	if not st.ok:
		return st
	var commits := log_all(limit)
	return {"ok": true, "status": st, "commits": commits, "rows": Layout.build(commits),
		"branches": branches(), "tags": tags(), "stashes": stashes(), "operation": operation(),
		"worktrees": worktrees(), "remotes": remotes(), "limit": limit}


func has_head() -> bool:
	return git(["rev-parse", "--verify", "--quiet", "HEAD"]).ok


func status() -> Dictionary:
	var r := git(["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=all"])
	if not r.ok:
		return r
	var s := {"ok": true, "head": "", "oid": "", "staged": [], "unstaged": [], "conflicts": [],
		"upstream": "", "ahead": 0, "behind": 0}
	var tokens := Git.split_nul(r.bytes)
	var i := 0
	while i < tokens.size():
		var t := tokens[i]
		i += 1
		match t.left(1):
			"#":
				if t.begins_with("# branch.head "):
					s.head = t.trim_prefix("# branch.head ")
				elif t.begins_with("# branch.upstream "):
					s.upstream = t.trim_prefix("# branch.upstream ")
				elif t.begins_with("# branch.ab "):
					s.ahead = absi(t.get_slice(" ", 2).to_int())
					s.behind = absi(t.get_slice(" ", 3).to_int())
				elif t.begins_with("# branch.oid "):
					s.oid = t.trim_prefix("# branch.oid ")
			"1", "2":
				var renamed := t.left(1) == "2"
				var f := t.split(" ", true, 9 if renamed else 8)
				var old := ""
				if renamed:
					old = tokens[i]
					i += 1
				var file: String = f[f.size() - 1]
				if f[1][0] != ".":
					s.staged.append({"path": file, "old": old if f[1][0] in "RC" else "", "code": f[1][0]})
				if f[1][1] != ".":
					s.unstaged.append({"path": file, "old": "", "code": f[1][1]})
			"u":
				var u := t.split(" ", true, 10)
				s.conflicts.append({"path": u[10], "code": u[1]})
			"?":
				s.unstaged.append({"path": t.substr(2), "old": "", "code": "?"})
	return s


func log_all(limit: int) -> Array:
	var args := ["log", "-z", "--date-order", "-n", limit, "--decorate=full", DATE,
		"--format=%H%x1f%P%x1f%an%x1f%ad%x1f%D%x1f%s",
		"--exclude=refs/stash", "--exclude=" + SNAP + "*", "--all"]
	if has_head():
		args.append("HEAD")
	args.append("--")
	var out := []
	for rec: String in Git.split_nul(git(args).bytes):
		var f := rec.split(SEP, true, 5)
		if f.size() == 6:
			out.append({"oid": f[0], "parents": f[1].split(" ", false), "author": f[2],
				"when": f[3], "refs": _refs(f[4]), "subject": f[5]})
	return out


static func _refs(text: String) -> Array:
	var out := []
	for item in text.split(", ", false):
		var current := item.begins_with("HEAD -> ")
		var full := item.trim_prefix("HEAD -> ").trim_prefix("tag: ")
		if full == "HEAD":
			out.append({"kind": "head", "name": "HEAD", "current": true})
		if full.begins_with("refs/remotes/") and full.ends_with("/HEAD"):
			continue   # only repeats the remote's main branch
		for kind in ["heads", "tags", "remotes"]:
			if full.begins_with("refs/" + kind + "/"):
				out.append({"kind": kind, "name": full.trim_prefix("refs/" + kind + "/"), "current": current})
	return out


func _records(args: Array, fields: int) -> Array:
	var out := []
	for line: String in git(args).out.split("\n", false):
		var f := line.split(SEP, true, fields - 1)
		if f.size() == fields:
			out.append(f)
	return out


func branches() -> Array:
	return _records(["for-each-ref", "--sort=refname",
		"--format=%(refname)%1f%(objectname)%1f%(HEAD)%1f%(worktreepath)%1f%(committerdate:unix)", "refs/heads"], 5
		).map(func(f): return {"name": f[0].trim_prefix("refs/heads/"), "oid": f[1],
			"current": f[2] == "*", "worktree": f[3], "time": f[4].to_int()})


func tags() -> Array:
	return _records(["for-each-ref", "--sort=-creatordate",
		"--format=%(refname)%1f%(objectname)%1f%(*objectname)", "refs/tags"], 3
		).map(func(f): return {"name": f[0].trim_prefix("refs/tags/"), "oid": f[2] if f[2] != "" else f[1]})


func stashes() -> Array:
	return _records(["stash", "list", "--format=%gd%x1f%H%x1f%at%x1f%gs"], 4
		).map(func(f): return {"ref": f[0], "oid": f[1], "time": f[2].to_int(), "text": f[3]})


func worktrees() -> Array:
	var out := []
	for t: String in Git.split_nul(git(["worktree", "list", "--porcelain", "-z"]).bytes):
		if t.begins_with("worktree "):
			out.append({"path": t.trim_prefix("worktree "), "branch": "", "missing": false})
		elif t.begins_with("branch "):
			out[-1].branch = t.trim_prefix("branch refs/heads/")
		elif t.begins_with("prunable"):
			out[-1].missing = true
	return out


func commit_info(oid: String) -> Dictionary:
	var m := git(["log", "-1", "--format=%an <%ae>%x1f%ad%x1f%B", DATE, oid, "--"])
	var f: PackedStringArray = m.out.split(SEP, true, 2)
	if f.size() < 3:
		return bad("That commit could not be read.")
	var t := Git.split_nul(git(["show", "--format=", "--name-status", "-z", "-m", "--first-parent", oid, "--"]).bytes)
	var files := []
	var i := 0
	while i + 1 < t.size():
		var code := t[i].strip_edges().left(1)
		if code in ["R", "C"] and i + 2 < t.size():
			files.append({"code": code, "old": t[i + 1], "path": t[i + 2]})
			i += 3
		else:
			files.append({"code": code, "old": "", "path": t[i + 1]})
			i += 2
	return {"ok": true, "author": f[0], "date": f[1], "message": f[2].strip_edges(), "files": files}


const DIFF := ["--no-ext-diff", "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/"]


func commit_diff(oid: String, file: Dictionary) -> Dictionary:
	var args := ["show", "--format=", "-m", "--first-parent"] + DIFF + [oid, "--", file.path]
	if file.old != "":
		args.append(file.old)
	return parse_diff(git(args).bytes)


func work_diff(file: Dictionary, staged: bool) -> Dictionary:
	if file.code == "?":
		return _untracked_diff(file.path)
	var args := ["diff"] + DIFF + (["--cached"] if staged else []) + ["--", file.path]
	if file.old != "":
		args.append(file.old)
	return parse_diff(git(args).bytes)


func _untracked_diff(file: String) -> Dictionary:
	var full := path.path_join(file)
	var f := FileAccess.open(full, FileAccess.READ)
	if f == null:
		return {"header": "", "hunks": [], "note": "This item can't be previewed.", "exact": false}
	if f.get_length() > 1_000_000:
		return {"header": "", "hunks": [], "note": "New file, too large to preview.", "exact": false}
	var bytes := f.get_buffer(f.get_length())
	if not is_text(bytes):
		return {"header": "", "hunks": [], "note": "New binary file.", "exact": false}
	var lines := bytes.get_string_from_utf8().trim_suffix("\n").split("\n")
	var body := "" if bytes.is_empty() else "+" + "\n+".join(lines) + "\n"
	return {"header": "", "hunks": [{"head": "New file", "body": body}], "note": "", "exact": false}


static func is_text(bytes: PackedByteArray) -> bool:
	return not bytes.has(0) and bytes.get_string_from_utf8().to_utf8_buffer() == bytes


## "exact" is false when the text did not survive decoding, so hunks must not be re-applied.
static func parse_diff(bytes: PackedByteArray) -> Dictionary:
	var out := {"header": "", "hunks": [], "note": "", "exact": is_text(bytes)}
	if bytes.is_empty():
		out.note = "No text changes to show."
		return out
	var text := bytes.get_string_from_utf8()
	var body := PackedStringArray()
	var head := ""
	for line in text.trim_suffix("\n").split("\n"):
		if line.begins_with("@@ "):
			if head == "":
				out.header = "\n".join(body) + "\n"
			else:
				out.hunks.append({"head": head, "body": "\n".join(body) + "\n"})
			head = line
			body.clear()
		else:
			body.append(line)
	if head == "":
		out.header = "\n".join(body) + "\n"
		out.note = "Binary file changed." if "Binary files" in text else "Only the name or mode changed."
	else:
		out.hunks.append({"head": head, "body": "\n".join(body) + "\n"})
	return out


# --- Staging and committing --------------------------------------------------

func stage(files: Array) -> Dictionary:
	return git(["add", "-A", "--"] + files)


func unstage(files: Array) -> Dictionary:
	return git(["reset", "-q", "--"] + files)


func apply_hunk(diff: Dictionary, index: int, reverse: bool) -> Dictionary:
	if not diff.exact:
		return bad("This file isn't plain UTF-8 text, so stage the whole file instead.")
	var h: Dictionary = diff.hunks[index]
	var tmp := _temp("hunk.patch", (diff.header + h.head + "\n" + h.body).to_utf8_buffer())
	var r := git(["apply", "--cached", "--whitespace=nowarn"] + (["--reverse"] if reverse else []) + [tmp])
	DirAccess.remove_absolute(tmp)
	return r


func discard(files: Array) -> Dictionary:
	var tracked := []
	var fresh := []
	for f in files:
		(fresh if f.code == "?" else tracked).append(f.path)
	if not tracked.is_empty():
		var s := save_snapshot("before-discard")
		if not s.ok:
			return s
		var r := git(["restore", "--worktree", "--"] + tracked)
		if not r.ok:
			return r
	for f in fresh:
		if trash.call(path.path_join(f)) != OK:
			return bad("Could not move %s to the Trash. It was left in place." % f)
	return good("Discarded %d %s." % [files.size(), "file" if files.size() == 1 else "files"])


func commit(message: String, amend := false) -> Dictionary:
	if message.strip_edges() == "":
		return bad("Write a commit message first.")
	var tmp := _temp("message.txt", message.to_utf8_buffer())
	var r := git(["commit", "--cleanup=strip" if not message.begins_with("#") else "--cleanup=whitespace",
		"-F", tmp] + (["--amend"] if amend else []))
	DirAccess.remove_absolute(tmp)
	if not r.ok and r.err == "":
		r.err = r.out.strip_edges()
	return r


## Removes the last commit but keeps its changes staged.
func undo_commit() -> Dictionary:
	if not git(["rev-parse", "--verify", "--quiet", "HEAD~1"]).ok:
		return bad("There is no earlier commit to go back to.")
	return git(["reset", "--soft", "HEAD~1"])


func last_message() -> String:
	return git(["log", "-1", "--format=%B"]).out.strip_edges()


# --- Branches, tags and stashes ----------------------------------------------

func check_name(name: String, kind := "heads") -> Dictionary:
	if name.begins_with("-") or not git(["check-ref-format", "refs/%s/%s" % [kind, name]]).ok:
		return bad("\"%s\" can't be used as a name. Avoid spaces and the characters ~ ^ : ? * [ \\" % name)
	return good()


func create_branch(name: String, at: String, switch_to: bool) -> Dictionary:
	var c := check_name(name)
	if not c.ok:
		return c
	return git(["switch", "-c", name, at] if switch_to else ["branch", "--no-track", name, at])


func switch_branch(name: String) -> Dictionary:
	return git(["switch", "--no-guess", name])


func rename_branch(from: String, to: String) -> Dictionary:
	var c := check_name(to)
	return git(["branch", "-m", from, to]) if c.ok else c


func is_merged(name: String, into := "HEAD") -> bool:
	return git(["merge-base", "--is-ancestor", "refs/heads/" + name, into]).ok


func delete_branch(name: String) -> Dictionary:
	var s := _save_ref("branch-" + name.validate_filename().replace(" ", "-"), "refs/heads/" + name)
	return git(["branch", "-D", name]) if s.ok else s


func create_tag(name: String, at: String, message: String) -> Dictionary:
	var c := check_name(name, "tags")
	if not c.ok:
		return c
	return git(["tag", "-a", "-m", message, name, at] if message != "" else ["tag", "--no-sign", name, at])


func delete_tag(name: String) -> Dictionary:
	return git(["tag", "-d", name])


func stash_save(message: String) -> Dictionary:
	var r := git(["stash", "push", "--include-untracked"] + (["-m", message] if message != "" else []))
	if r.ok and "No local changes" in r.out:
		return bad("There are no changes to stash.")
	return r


## Stash numbers shift, so the commit is checked before anything is touched.
func stash_do(action: String, stash: Dictionary) -> Dictionary:
	var now := git(["rev-parse", "--verify", "--quiet", stash.ref])
	if now.out.strip_edges() != stash.oid:
		return bad("The stash list has changed. Refresh and try again.")
	if action == "drop":
		var s := _save_ref("dropped-stash", stash.oid)
		if not s.ok:
			return s
	return _merge_result(git(["stash", action, stash.ref]))


# --- Combining work ----------------------------------------------------------

## Conflicts are a normal outcome, reported as ok with conflicted = true.
func _merge_result(r: Dictionary) -> Dictionary:
	r["conflicted"] = false
	if not r.ok:
		if not status().get("conflicts", []).is_empty():
			r.ok = true
			r.conflicted = true
		elif r.err == "":
			r.err = r.out.strip_edges()
	return r


func merge(ref: String, no_ff := false) -> Dictionary:
	return _merge_result(git(["merge", "--no-edit"] + (["--no-ff"] if no_ff else []) + [ref]))


func rebase(onto: String) -> Dictionary:
	return _merge_result(git(["rebase", "--no-autostash", onto]))


func cherry_pick(oid: String) -> Dictionary:
	return _merge_result(git(["cherry-pick", oid]))


func revert(oid: String) -> Dictionary:
	return _merge_result(git(["revert", "--no-edit", oid]))


func reset(oid: String, mode: String) -> Dictionary:
	if mode == "hard":
		var s := save_snapshot("before-reset")
		if not s.ok:
			return s
	return git(["reset", "--" + mode, oid])


func operation() -> String:
	for p in ["rebase-merge", "rebase-apply"]:
		if DirAccess.dir_exists_absolute(git_dir.path_join(p)):
			return "rebase"
	for p in {"MERGE_HEAD": "merge", "CHERRY_PICK_HEAD": "cherry-pick", "REVERT_HEAD": "revert"}:
		if FileAccess.file_exists(git_dir.path_join(p)):
			return {"MERGE_HEAD": "merge", "CHERRY_PICK_HEAD": "cherry-pick", "REVERT_HEAD": "revert"}[p]
	return ""


func operation_do(action: String) -> Dictionary:
	var op := operation()
	if op == "":
		return bad("Nothing is in progress.")
	if op == "merge" and action == "continue":
		return _merge_result(git(["commit", "--no-edit"]))
	return _merge_result(git([op, "--" + action]))


# --- Remotes -----------------------------------------------------------------
# Only fetch() and push() here, and the first download of a shared submodule, use the network.

func remotes() -> Array:
	return Array(git(["remote"]).out.split("\n", false))


## Nothing can answer a password prompt here, so sign-in problems fail with a message instead.
func _online(args: Array) -> Dictionary:
	var extra := ["-c", "http.lowSpeedLimit=1", "-c", "http.lowSpeedTime=30"]
	if OS.get_environment("GIT_SSH_COMMAND") == "" and OS.get_environment("GIT_SSH") == "":
		var ssh: String = git(["config", "--get", "core.sshCommand"]).out.strip_edges()
		if ssh == "" or ssh.get_slice(" ", 0).get_file() == "ssh":
			extra += ["-c", "core.sshCommand=%s -o BatchMode=yes -o ConnectTimeout=15" % (ssh if ssh != "" else "ssh")]
	var r := git(extra + args)
	if not r.ok and ("Permission denied (publickey" in r.err or "could not read Username" in r.err
			or "Authentication failed" in r.err or "Host key verification failed" in r.err):
		r.err = "The server didn't accept your sign-in. Run \"git fetch\" once in a terminal to set it up, then try again.\n\n" + r.err
	return r


## Updates what is known about the remotes. Your branches and files are not touched.
func fetch() -> Dictionary:
	if remotes().is_empty():
		return bad("This project has no remote.")
	var r := _online(["fetch", "--all"])
	if not r.ok:
		return r
	var st := status()
	if st.upstream == "":
		return good("Fetched.")
	if st.behind == 0:
		return good("Fetched. Nothing new on %s." % st.upstream)
	return good("Fetched. %s has %d new %s. To bring them in, right-click it in History and merge or rebase." % [
		st.upstream, st.behind, "commit" if st.behind == 1 else "commits"])


## Where the current branch would be pushed: { ok, remote, branch, fresh }.
func push_target() -> Dictionary:
	var name: String = git(["symbolic-ref", "--quiet", "--short", "HEAD"]).out.strip_edges()
	if name == "" or not has_head():
		return bad("Switch to a branch with at least one commit first.")
	var remote: String = git(["config", "--get", "branch.%s.remote" % name]).out.strip_edges()
	var target: String = git(["config", "--get", "branch.%s.merge" % name]).out.strip_edges()
	var all := remotes()
	if remote in all and target.begins_with("refs/heads/"):
		var known: bool = git(["show-ref", "--verify", "--quiet", "refs/remotes/%s/%s" % [remote, target.trim_prefix("refs/heads/")]]).ok
		return {"ok": true, "err": "", "remote": remote, "branch": target.trim_prefix("refs/heads/"), "local": name, "fresh": not known}
	if all.is_empty():
		return bad("This project has no remote to push to.")
	if all.size() > 1 and not "origin" in all:
		return bad("There are several remotes and none is called origin. Set one for this branch in a terminal first.")
	return {"ok": true, "err": "", "remote": "origin" if "origin" in all else all[0], "branch": name, "local": name, "fresh": true}


## Pushes one branch. Never forces, so it can't remove commits from the server.
func push(target: Dictionary) -> Dictionary:
	var r := _online(["push", "--set-upstream", target.remote, "refs/heads/%s:refs/heads/%s" % [target.local, target.branch]])
	if r.ok:
		return good("%s is up to date on %s." % [target.branch, target.remote])
	if "[rejected]" in r.err and ("fetch first" in r.err or "non-fast-forward" in r.err):
		return bad("%s on %s has commits you don't have. Nothing was pushed.\n\nFetch, merge or rebase onto %s/%s, then push again." % [
			target.branch, target.remote, target.remote, target.branch])
	return r


# --- Conflicts ---------------------------------------------------------------

## Returns { ok, mode: "text" | "sides", model, has_a, has_b, note }.
func load_conflict(file: String) -> Dictionary:
	var blobs := {}
	for t: String in Git.split_nul(git(["ls-files", "-u", "-z", "--", file]).bytes):
		var tab := t.find("\t")
		var meta := t.left(tab).split(" ")
		blobs[meta[2]] = {"oid": meta[1], "mode": meta[0]}
	if blobs.is_empty():
		return bad("This file no longer has a conflict.")
	var out := {"ok": true, "mode": "sides", "model": null, "has_a": blobs.has("2"),
		"has_b": blobs.has("3"), "note": ""}
	if not (out.has_a and out.has_b):
		out.note = "One side deleted this file and the other changed it. Keep it or delete it."
		return out
	var files := []
	for n in ["2", "1", "3"]:
		var data := PackedByteArray()
		if blobs.has(n):
			if blobs[n].mode not in ["100644", "100755"]:
				out.note = "This is a link or a nested repository. Take one side whole."
				return out
			data = git(["cat-file", "blob", blobs[n].oid]).bytes
			if not is_text(data):
				out.note = "This file is binary or not UTF-8 text. Take one side whole."
				return out
		files.append(_temp("side" + n, data))
	var r := git(["merge-file", "-p", "--diff3", "--marker-size=%d" % Conflict.MARK] + files)
	for f in files:
		DirAccess.remove_absolute(f)
	var model := Conflict.new()
	if r.code < 0 or r.code > 127 or not model.load_text(r.out):
		out.note = "This file could not be split into sections. Take one side whole."
		return out
	out.mode = "text"
	out.model = model
	return out


func save_resolution(file: String, text: String) -> Dictionary:
	var f := FileAccess.open(path.path_join(file), FileAccess.WRITE)
	if f == null:
		return bad("Could not write %s." % file)
	f.store_buffer(text.to_utf8_buffer())
	f.close()
	return git(["add", "--", file])


func take_side(file: String, side: String, exists: bool) -> Dictionary:
	if not exists:
		return git(["rm", "-q", "-f", "--", file])
	var r := git(["checkout", "--ours" if side == "a" else "--theirs", "--", file])
	return git(["add", "--", file]) if r.ok else r


# --- Snapshots and recovery --------------------------------------------------

## Saves the current commit plus uncommitted changes to tracked files.
func save_snapshot(label: String) -> Dictionary:
	if not has_head():
		return bad("Make a first commit before using this, so there is something to go back to.")
	var r := git(["stash", "create", "Rootstock " + label])
	if not r.ok:
		return bad("A safety snapshot could not be saved, so nothing was changed.\n" + r.err)
	var oid: String = r.out.strip_edges()
	return _save_ref(label, oid if oid != "" else "HEAD")


func _save_ref(label: String, target: String) -> Dictionary:
	var name := "%s%d-%d-%s-%s" % [SNAP, int(Time.get_unix_time_from_system()), Time.get_ticks_usec(),
		Time.get_datetime_string_from_system().replace("-", "").replace(":", ""), label]
	var r := git(["update-ref", name, target])
	return r if r.ok else bad("A safety snapshot could not be saved, so nothing was changed.\n" + r.err)


func snapshots() -> Array:
	return _records(["for-each-ref", "--sort=-refname",
		"--format=%(refname)%1f%(objectname)%1f%(parent)%1f%(subject)", SNAP], 4
		).map(func(f):
			var tail: PackedStringArray = f[0].trim_prefix(SNAP).split("-", true, 3)
			return {"ref": f[0], "oid": f[1], "time": tail[0].to_int(), "when": _stamp(tail[2]), "label": tail[-1].replace("-", " "),
				"changes": f[2].split(" ", false).size() > 1 and (f[3].begins_with("Rootstock ")
					or f[3].begins_with("On ") or f[3].begins_with("WIP on ")), "text": f[3]})


static func _stamp(t: String) -> String:
	return "%s-%s-%s %s:%s" % [t.substr(0, 4), t.substr(4, 2), t.substr(6, 2), t.substr(9, 2), t.substr(11, 2)]


func apply_snapshot(oid: String) -> Dictionary:
	return _merge_result(git(["stash", "apply", oid]))


func clear_snapshots(older_than_days: int) -> Dictionary:
	var cutoff := int(Time.get_unix_time_from_system()) - older_than_days * 86400
	var n := 0
	for s in snapshots():
		if s.time <= cutoff:
			var r := git(["update-ref", "-d", s.ref, s.oid])
			if not r.ok:
				return r
			n += 1
	return good("Removed %d snapshots." % n)


func reflog() -> Array:
	if not has_head():
		return []
	return _records(["reflog", "show", "-n", 300, DATE, "--format=%H%x1f%gd%x1f%gs", "HEAD"], 3
		).map(func(f): return {"oid": f[0], "when": f[1].get_slice("{", 1).trim_suffix("}"), "text": f[2]})


func lost_commits() -> Array:
	var out := []
	for line: String in git(["fsck", "--dangling", "--connectivity-only", "--no-progress"]).out.split("\n", false):
		if line.begins_with("dangling commit ") and out.size() < 100:
			var oid := line.trim_prefix("dangling commit ")
			var f: PackedStringArray = git(["log", "-1", DATE, "--format=%ad%x1f%s", oid, "--"]).out.strip_edges().split(SEP)
			if f.size() == 2:
				out.append({"oid": oid, "when": f[0], "text": f[1]})
	return out


# --- Upkeep ------------------------------------------------------------------

func default_branch() -> String:
	var names := branches().map(func(b): return b.name)
	for n in ["main", "master", "trunk", "develop"]:
		if n in names:
			return n
	return status().get("head", "")


func merged_branches(base: String) -> Array:
	return _records(["for-each-ref", "--merged=refs/heads/" + base,
		"--format=%(refname)%1f%(worktreepath)%1f%(committerdate:unix)", "refs/heads"], 3
		).filter(func(f): return f[1] == "" and f[0] != "refs/heads/" + base
		).map(func(f): return {"name": f[0].trim_prefix("refs/heads/"), "time": f[2].to_int()})


## Re-checks each branch just before deleting it.
func delete_merged(names: Array, base: String) -> Dictionary:
	for n in names:
		if not is_merged(n, "refs/heads/" + base):
			return bad("%s is no longer fully merged into %s, so it was kept." % [n, base])
		var r := delete_branch(n)
		if not r.ok:
			return r
	return good("Deleted %d branches." % names.size())


func health() -> Dictionary:
	var c := {}
	for line: String in git(["count-objects", "-v"]).out.split("\n", false):
		var f := line.split(": ")
		if f.size() == 2:
			c[f[0]] = f[1].to_int()
	var base := default_branch()
	return {"ok": true, "loose": c.get("count", 0), "loose_kb": c.get("size", 0), "packs": c.get("packs", 0),
		"pack_kb": c.get("size-pack", 0), "objects": c.get("in-pack", 0) + c.get("count", 0),
		"garbage": c.get("garbage", 0), "base": base,
		"merged": merged_branches(base) if base != "" and has_head() else [],
		"missing_worktrees": worktrees().filter(func(w): return w.missing).size(),
		"snapshots": snapshots().size(), "stashes": stashes().size(),
		"name": git(["config", "user.name"]).out.strip_edges(), "email": git(["config", "user.email"]).out.strip_edges()}


func tidy() -> Dictionary:
	var r := git(["gc", "--quiet"])
	return git(["worktree", "prune"]) if r.ok else r


func verify() -> Dictionary:
	var r := git(["fsck", "--full", "--no-dangling", "--no-progress"])
	if not r.ok:
		return bad("Git found problems:\n" + (r.err + "\n" + r.out).strip_edges())
	return good((r.err + "\n" + r.out).strip_edges())


func large_files(count := 25) -> Array:
	var sizes := []
	for line: String in git(["cat-file", "--batch-all-objects", "--batch-check=%(objecttype) %(objectname) %(objectsize) %(objectsize:disk)"]
			).out.split("\n", false):
		if line.begins_with("blob "):
			var f := line.split(" ")
			sizes.append([f[2].to_int(), f[1], f[3].to_int()])
	sizes.sort_custom(func(a, b): return a[0] > b[0])
	sizes = sizes.slice(0, count)
	var wanted := {}
	for s in sizes:
		wanted[s[1]] = ""
	for line: String in git(["rev-list", "--objects", "--all"]).out.split("\n", false):
		var sp := line.find(" ")
		if sp > 0 and wanted.get(line.left(sp), "x") == "":
			wanted[line.left(sp)] = line.substr(sp + 1)
	return sizes.map(func(s): return {"size": s[0], "oid": s[1], "disk": s[2], "path": wanted[s[1]]})


func backup(target: String) -> Dictionary:
	if not has_head():
		return bad("There are no commits to back up yet.")
	var r := git(["bundle", "create", target, "--all", "HEAD"])
	return git(["bundle", "verify", target]) if r.ok else r


func _temp(name: String, data: PackedByteArray) -> String:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://tmp"))
	var full := ProjectSettings.globalize_path("user://tmp/%d-%d-%s" % [OS.get_process_id(), Time.get_ticks_usec(), name])
	var f := FileAccess.open(full, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()
	return full
