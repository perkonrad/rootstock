extends SceneTree
## Run: godot --headless --path . -s tests/run_tests.gd
## Works only inside a fresh temporary folder.

const Git := preload("res://src/git_runner.gd")
const Repo := preload("res://src/git_repo.gd")
const Trees := preload("res://src/worktrees.gd")
const Layout := preload("res://src/graph_layout.gd")

var passed := 0
var failed := 0
var base_dir := ""


func check(what: String, cond: bool, extra = "") -> void:
	if cond:
		passed += 1
	else:
		failed += 1
		print("FAIL  ", what, "  ", extra)


func put(r: Repo, file: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(r.path.path_join(file).get_base_dir())
	var f := FileAccess.open(r.path.path_join(file), FileAccess.WRITE)
	f.store_string(text)
	f.close()


func read(r: Repo, file: String) -> String:
	return FileAccess.get_file_as_string(r.path.path_join(file))


func save(r: Repo, file: String, text: String, message: String) -> void:
	put(r, file, text)
	r.stage([file])
	var c := r.commit(message)
	check("commit " + message, c.ok, c.err)


func fresh(name: String) -> Repo:
	var dir := base_dir.path_join(name)
	DirAccess.make_dir_recursive_absolute(dir)
	var r := Repo.new()
	check("create " + name, r.create(dir).ok)
	r.git(["symbolic-ref", "HEAD", "refs/heads/main"])
	for kv in [["user.name", "Test"], ["user.email", "test@example.com"], ["commit.gpgsign", "false"],
			["tag.gpgsign", "false"], ["core.hooksPath", ".git/hooks"], ["core.autocrlf", "false"]]:
		r.git(["config", kv[0], kv[1]])
	return r


func _init() -> void:
	base_dir = OS.get_environment("ROOTSTOCK_TEST_DIR")
	if base_dir == "" or not DirAccess.dir_exists_absolute(base_dir):
		print("Set ROOTSTOCK_TEST_DIR to an empty folder.")
		quit(2)
		return
	# ROOTSTOCK_PART picks a group, so the groups can run side by side.
	var parts := [
		[test_layout, test_dates, test_basics, test_hunks, test_safety, test_refresh_during_changes],
		[test_conflict, test_conflict_kinds, test_rebase, test_upkeep, test_carry, test_remote],
		[test_shared_submodules]]
	var part := OS.get_environment("ROOTSTOCK_PART")
	for i in parts.size():
		if part == "" or part.to_int() == i:
			for t in parts[i]:
				t.call()
	print("%d passed, %d failed" % [passed, failed])
	quit(1 if failed else 0)


func test_layout() -> void:
	var c := func(o, p): return {"oid": o, "parents": p}
	var rows := Layout.build([c.call("m", ["a", "b"]), c.call("b", ["r"]), c.call("a", ["r"]), c.call("r", [])])
	check("merge at column 0", rows[0].col == 0)
	check("second parent gets its own lane", rows[1].col == 1)
	check("first parent stays in lane", rows[2].col == 0)
	check("lanes join at the root", rows[3].col == 0 and rows[3].top.size() >= 1, rows[3])
	check("root has nothing below", rows[3].bottom.is_empty())
	# Every line leaving a row must continue at the same lane in the next row.
	for i in rows.size() - 1:
		var ends := {}
		for s in rows[i].bottom: ends[s[1]] = true
		var starts := {}
		for s in rows[i + 1].top: starts[s[0]] = true
		check("rows %d and %d connect" % [i, i + 1], ends.keys().all(func(k): return starts.has(k))
			and starts.keys().all(func(k): return ends.has(k)), [ends, starts])


func test_basics() -> void:
	var r := fresh("basics repo")
	var s := r.snapshot()
	check("empty repository opens", s.ok and s.commits.is_empty(), s)
	put(r, "naïve file.txt", "hello\n")
	put(r, "-dash.txt", "x\n")
	put(r, "star*.txt", "x\n")
	put(r, "star1.txt", "x\n")
	check("untracked listed", r.status().unstaged.size() == 4, r.status().unstaged)
	r.stage(["star*.txt"])
	check("a * in a name is literal", r.status().staged.size() == 1, r.status().staged)
	r.unstage(["star*.txt"])
	check("unstage before first commit", r.status().staged.is_empty())
	r.stage(["naïve file.txt", "-dash.txt", "star*.txt", "star1.txt"])
	check("blank message refused", not r.commit("  \n").ok)
	check("first commit", r.commit("First: ünïcode\n\nBody").ok)
	check("clean after commit", r.status().staged.is_empty() and r.status().unstaged.is_empty())
	check("subject kept", r.log_all(10)[0].subject == "First: ünïcode")
	check("undo refuses the first commit", not r.undo_commit().ok)
	save(r, "b.txt", "1\n", "Second")
	check("undo commit", r.undo_commit().ok and r.status().staged.size() == 1)
	r.commit("Second again")
	check("amend", r.commit("Second amended", true).ok and r.last_message() == "Second amended")
	check("bad branch name refused", not r.create_branch("two words", "HEAD", false).ok)
	check("option-like name refused", not r.create_branch("--force", "HEAD", false).ok)
	check("branch created", r.create_branch("feature/x", "HEAD", true).ok and r.status().head == "feature/x")
	check("branch renamed", r.rename_branch("feature/x", "feature/y").ok and r.status().head == "feature/y")
	check("tag", r.create_tag("v1", "HEAD", "note").ok and r.tags()[0].oid == r.status().oid, r.tags())
	r.git(["mv", "b.txt", "c d.txt"])
	var st: Array = r.status().staged
	check("rename parsed", st.size() == 1 and st[0].path == "c d.txt" and st[0].old == "b.txt", st)
	r.commit("Rename")
	var info := r.commit_info("HEAD")
	check("commit files", info.files.size() == 1 and info.files[0].old == "b.txt", info)
	put(r, "c d.txt", "changed\n")
	put(r, "new.txt", "new\n")
	check("stash includes untracked", r.stash_save("wip").ok and r.status().unstaged.is_empty())
	var item: Dictionary = r.stashes()[0]
	check("stash listed", "wip" in item.text, item)
	check("stash pop", r.stash_do("pop", item).ok and r.status().unstaged.size() == 2)
	check("stale stash refused", not r.stash_do("drop", item).ok)


func test_dates() -> void:
	var was := OS.get_environment("TZ")
	OS.set_environment("TZ", "Europe/Stockholm")
	var r := fresh("dates")
	put(r, "a", "1")
	r.stage(["a"])
	OS.set_environment("GIT_AUTHOR_DATE", "2026-07-01T10:00:00+0000")
	OS.set_environment("GIT_COMMITTER_DATE", "2026-07-01T10:00:00+0000")
	r.commit("Summer")
	OS.set_environment("GIT_AUTHOR_DATE", "2026-01-01T10:00:00+0000")
	r.commit("Winter", true)
	OS.unset_environment("GIT_AUTHOR_DATE")
	OS.unset_environment("GIT_COMMITTER_DATE")
	check("summer time applied", r.log_all(5)[0].when == "2026-07-01 12:00", r.log_all(5)[0].when)
	check("list and details agree", r.commit_info("HEAD").date == r.log_all(5)[0].when)
	r.create_branch("later", "HEAD", true)
	check("reflog shows when HEAD moved", not r.reflog()[0].when.begins_with("2026-07-01"), r.reflog()[0])
	r.save_snapshot("some-label")
	var s: Dictionary = r.snapshots()[0]
	check("snapshot date and label", s.when.length() == 16 and s.when[13] == ":" and s.label == "some label", s)
	if was == "":
		OS.unset_environment("TZ")
	else:
		OS.set_environment("TZ", was)


func test_hunks() -> void:
	var r := fresh("hunks")
	var lines := range(1, 41).map(func(n): return "line %d" % n)
	save(r, "f.txt", "\n".join(lines) + "\n", "Base")
	lines[1] = "changed 2"
	lines[36] = "changed 37"
	put(r, "f.txt", "\n".join(lines) + "\n")
	var d := r.work_diff({"path": "f.txt", "old": "", "code": "M"}, false)
	check("two hunks", d.hunks.size() == 2, d.hunks.size())
	var a := r.apply_hunk(d, 1, false)
	check("stage second hunk", a.ok, a.err)
	var staged := r.git(["show", ":f.txt"])
	check("only that hunk staged", "changed 37" in staged.out and not "changed 2\n" in staged.out)
	var sd := r.work_diff({"path": "f.txt", "old": "", "code": "M"}, true)
	check("unstage hunk", r.apply_hunk(sd, 0, true).ok and r.status().staged.is_empty())
	var f := FileAccess.open(r.path.path_join("latin.txt"), FileAccess.WRITE)
	f.store_buffer(PackedByteArray([0x63, 0x61, 0x66, 0xe9, 0x0a]))
	f.close()
	r.stage(["latin.txt"])
	check("non-UTF-8 hunk refused", not r.apply_hunk(r.work_diff({"path": "latin.txt", "old": "", "code": "A"}, true), 0, true).ok)


func fork(r: Repo, file: String, base: String, ours: String, theirs: String) -> void:
	save(r, file, base, "Base")
	r.create_branch("other", "HEAD", true)
	save(r, file, theirs, "Theirs")
	r.switch_branch("main")
	save(r, file, ours, "Ours")


func test_conflict() -> void:
	var r := fresh("conflict")
	var top := "name: web\n=======\n"
	fork(r, "c.yml", top + "timeout: 30\nx\ny\nz\nend: 1\n", top + "timeout: 45\nx\ny\nz\nend: 2\n", top + "timeout: 60\nx\ny\nz\nend: 3\n")
	var m := r.merge("other")
	check("merge reports conflict", m.ok and m.conflicted, m)
	check("operation is merge", r.operation() == "merge")
	check("continue refused while unresolved", r.operation_do("continue").conflicted)
	var c := r.load_conflict("c.yml")
	check("text conflict", c.ok and c.mode == "text", c)
	check("two conflicts", c.model.conflict_count() == 2, c.model.chunks)
	check("ancestor shown", c.model.chunks[1].base == "timeout: 30\n", c.model.chunks)
	c.model.choose(1, "b")
	check("one left", c.model.remaining() == 1)
	c.model.choose(3, "ab")
	check("result built", c.model.build() == top + "timeout: 60\nx\ny\nz\nend: 2\nend: 3\n", c.model.build())
	check("saved", r.save_resolution("c.yml", c.model.build()).ok and r.status().conflicts.is_empty())
	check("continue", r.operation_do("continue").ok and r.operation() == "")
	check("merge has two parents", r.log_all(1)[0].parents.size() == 2)


func test_conflict_kinds() -> void:
	var r := fresh("kinds")
	fork(r, "k.txt", "one\n", "two\n", "three\n")
	r.merge("other")
	check("abort restores", r.operation_do("abort").ok and read(r, "k.txt") == "two\n" and r.operation() == "")
	r.merge("other")
	check("take side b", r.take_side("k.txt", "b", true).ok and read(r, "k.txt") == "three\n")
	r.operation_do("continue")
	save(r, "gone.txt", "a\n", "Add gone")
	r.create_branch("del", "HEAD", true)
	r.git(["rm", "-q", "gone.txt"])
	r.commit("Delete it")
	r.switch_branch("main")
	save(r, "gone.txt", "b\n", "Change it")
	r.merge("del")
	var c := r.load_conflict("gone.txt")
	check("delete/change offers sides", c.ok and c.mode == "sides" and c.has_a and not c.has_b, c)
	check("take deletion", r.take_side("gone.txt", "b", false).ok and r.status().conflicts.is_empty())
	check("finish", r.operation_do("continue").ok and not FileAccess.file_exists(r.path.path_join("gone.txt")))


func test_safety() -> void:
	var r := fresh("safety")
	save(r, "a.txt", "good\n", "Base")
	put(r, "a.txt", "precious\n")
	put(r, "junk.txt", "junk\n")
	var trashed := []
	r.trash = func(p): trashed.append(p); return DirAccess.remove_absolute(p)
	var d := r.discard(r.status().unstaged)
	check("discard", d.ok and read(r, "a.txt") == "good\n", d)
	check("untracked went to trash", trashed.size() == 1 and trashed[0].ends_with("junk.txt"))
	var snap: Dictionary = r.snapshots()[0]
	check("snapshot holds changes", snap.changes, snap)
	check("discard recovered", r.apply_snapshot(snap.oid).ok and read(r, "a.txt") == "precious\n")
	r.reset("HEAD", "hard")
	check("hard reset leaves a snapshot", r.snapshots().size() == 2)
	check("snapshots stay out of the graph", r.log_all(50).size() == 1, r.log_all(50).size())
	r.create_branch("solo", "HEAD", true)
	save(r, "s.txt", "s\n", "Solo work")
	var oid: String = r.status().oid
	r.switch_branch("main")
	check("not merged", not r.is_merged("solo"))
	check("delete branch", r.delete_branch("solo").ok)
	check("branch recoverable", r.snapshots().any(func(s): return s.oid == oid))
	check("cannot delete the current branch", not r.delete_branch("main").ok)
	r.clear_snapshots(30)
	check("recent snapshots kept", r.snapshots().size() >= 3)


func test_rebase() -> void:
	var r := fresh("rebase")
	fork(r, "r.txt", "one\n", "two\n", "three\n")
	r.switch_branch("other")
	check("rebase conflict", r.rebase("main").conflicted and r.operation() == "rebase")
	r.take_side("r.txt", "b", true)
	var c := r.operation_do("continue")
	check("rebase continues", c.ok and r.operation() == "" and r.status().head == "other", c)
	check("history is straight", r.log_all(10).all(func(x): return x.parents.size() < 2))
	check("revert", r.revert("HEAD").ok and read(r, "r.txt") == "two\n")


func test_upkeep() -> void:
	var r := fresh("upkeep")
	save(r, "big.bin", "x".repeat(200000), "Big")
	r.create_branch("done", "HEAD", true)
	save(r, "d.txt", "d\n", "Done work")
	r.switch_branch("main")
	r.merge("done")
	r.create_branch("open", "HEAD", true)
	save(r, "o.txt", "o\n", "Open work")
	r.switch_branch("main")
	var h := r.health()
	check("merged branches found", h.merged.size() == 1 and h.merged[0].name == "done", h.merged)
	check("unmerged refused", not r.delete_merged(["open"], "main").ok)
	check("merged deleted", r.delete_merged(["done"], "main").ok and r.branches().size() == 2)
	check("large file named", r.large_files(1)[0].path == "big.bin", r.large_files(1))
	check("verify", r.verify().ok)
	check("tidy packs objects", r.tidy().ok and r.health().loose < h.loose, r.health())
	r.commit("throwaway") # nothing staged, must fail with a message
	check("empty commit explains itself", r.commit("nothing").err != "")
	var file := base_dir.path_join("backup.bundle")
	check("backup", r.backup(file).ok and FileAccess.file_exists(file))
	var dir := base_dir.path_join("restored")
	check("backup restores", Git.run(base_dir, ["clone", "-q", file, dir]).ok and FileAccess.file_exists(dir.path_join("big.bin")))
	check("reflog", r.reflog().size() > 3)
	check("lost commits runs", r.lost_commits() is Array)


func count_stores(dir: String) -> int:
	# Every real clone has its own "objects" folder.
	var n := 0
	for d in DirAccess.get_directories_at(dir):
		n += 1 if d == "objects" else count_stores(dir.path_join(d))
	return n


func test_shared_submodules() -> void:
	var lib := fresh("lib")
	save(lib, "lib.txt", "v1\n", "Lib one")
	var r := fresh("app")
	save(r, "app.txt", "app\n", "App")
	var a := r.git(["-c", "protocol.file.allow=always", "submodule", "add", "--quiet", lib.path, "libs/lib one"])
	check("submodule added", a.ok, a.err)
	r.commit("Add lib")
	var o := Trees.overview(r)
	check("first copy recognised", o.stores.size() == 1 and o.trees[0].subs[0].state == "first", o)

	var two := base_dir.path_join("app two")
	check("mode is off at first", not Trees.shared_mode(r))
	check("mode on", Trees.set_shared_mode(r, true).ok and Trees.shared_mode(r))
	var w := Trees.add(r, two, "feature", "HEAD")
	check("worktree added", w.ok, w)
	o = Trees.overview(r)
	check("submodule is a shared worktree", o.trees[1].subs[0].state == "shared", o.trees[1])
	check("one clone only", count_stores(r.git_dir.path_join("modules")) == 1 and count_stores(two) == 0
		and count_stores(r.git_dir.path_join("worktrees")) == 0)
	check("submodule files present", FileAccess.file_exists(two.path_join("libs/lib one/lib.txt")))
	check("new worktree is clean", o.trees[1].changes == 0, o.trees[1])
	var st := Git.run(two, ["submodule", "status"])
	check("plain git accepts it", st.ok and st.out.begins_with(" "), st)
	var up := Git.run(two, ["submodule", "update", "--init"])
	check("plain update does not clone", up.ok and count_stores(r.git_dir) == 2, [up, count_stores(r.git_dir)])

	Git.run(r.path, ["submodule", "update", "--init"])
	Git.run(two, ["submodule", "update", "--init"])
	Git.run(two, ["submodule", "sync"])
	for tree in [r.path, two]:
		var where: String = tree.path_join("libs/lib one")
		check("checkouts stay separate after plain updates", Trees.at(where) != null and Trees.at(where).path == where, where)
	var sub := Trees.at(two.path_join("libs/lib one"))
	for kv in [["user.name", "T"], ["user.email", "t@example.com"], ["commit.gpgsign", "false"]]:
		sub.git(["config", kv[0], kv[1]])
	save(sub, "lib.txt", "v2\n", "Lib two")
	var oid: String = sub.status().oid
	var first := Trees.at(r.path.path_join("libs/lib one"))
	check("commit visible in the other checkout at once", first.git(["cat-file", "-e", oid]).ok)
	var app2 := Trees.at(two)
	app2.stage(["libs/lib one"])
	check("parent records the new commit", app2.commit("Bump lib").ok)
	r.merge("feature")
	check("main is behind its record", Trees.overview(r).trees[0].subs[0].head != oid)
	check("match recorded", Trees.match_recorded(r, r.path).ok and Trees.overview(r).trees[0].subs[0].head == oid)

	# A worktree made with plain git gets its own clone; sharing must replace it.
	var three := base_dir.path_join("app three")
	r.git(["worktree", "add", "-q", "-b", "third", three])
	Git.run(three, ["-c", "protocol.file.allow=always", "submodule", "update", "--init", "--reference", first.git_dir])
	var third := Trees.at(three.path_join("libs/lib one"))
	if third != null and third.path.ends_with("lib one"):
		third.git(["branch", "keep-me"])
	o = Trees.overview(r)
	var t3: Dictionary = o.trees.filter(func(t): return t.path.ends_with("app three"))[0]
	check("separate clone detected", t3.subs[0].state == "separate", t3)
	put(third, "ignored.tmp", "x")
	check("dirty copy left alone", not Trees.share(r, t3.path, t3.subs[0].name).ok)
	DirAccess.remove_absolute(third.path.path_join("ignored.tmp"))
	var trashed := []
	r.trash = func(p): trashed.append(p); return OK if OS.execute("rm", ["-rf", p]) == 0 else FAILED
	var sh := Trees.share(r, t3.path, t3.subs[0].name)
	check("share", sh.ok, sh)
	check("old copy went to trash", trashed.size() == 2, trashed)
	t3 = Trees.overview(r).trees.filter(func(t): return t.path.ends_with("app three"))[0]
	check("now shared", t3.subs[0].state == "shared" and t3.changes == 0, t3)
	check("still one clone", count_stores(r.git_dir) == 2, count_stores(r.git_dir))
	check("its branch survived", "keep-me" in first.git(["for-each-ref", "refs/rootstock/adopted"]).out)
	check("main worktree protected", not Trees.remove(r, r.path).ok)
	put(app2, "libs/lib one/new.txt", "x")
	check("dirty submodule blocks removal", not Trees.remove(r, app2.path).ok)
	DirAccess.remove_absolute(app2.path.path_join("libs/lib one/new.txt"))
	var rm := Trees.remove(r, app2.path)
	check("removed", rm.ok and not DirAccess.dir_exists_absolute(two), rm)
	check("shared copy forgets it", Trees.list(first).size() == 2, Trees.list(first))
	check("shared copy healthy", first.verify().ok and r.verify().ok)

	check("unsafe names refused", not Trees.is_safe(r.path, "../../x", "a") and not Trees.is_safe(r.path, "a", "../b")
		and not Trees.is_safe(r.path, "a", ".git/hooks") and not Trees.is_safe(r.path, "a", "-x"))
	DirAccess.open(r.path).create_link(base_dir, "link")
	check("symlinked path refused", not Trees.is_safe(r.path, "a", "link/b"))

	Git.run(lib.path, ["fetch", "-q", first.git_dir, "%s:refs/heads/published" % oid])
	# First download, from a fresh clone that has no submodule copy yet.
	var c := base_dir.path_join("clone")
	Git.run(base_dir, ["clone", "-q", r.path, c])
	var cr := Trees.at(c)
	check("nothing local yet", not Trees.overview(cr).stores[0].exists)
	Trees.set_shared_mode(cr, true)
	var d := Trees.download_first(cr, "libs/lib one")
	check("first download", d.ok, d)
	o = Trees.overview(cr)
	check("first download is clean", o.trees[0].subs[0].state == "first" and o.trees[0].changes == 0, o.trees[0])
	check("then shared without another", Trees.add(cr, base_dir.path_join("clone two"), "x", "HEAD").ok
		and Trees.overview(cr).trees[1].subs[0].state == "shared")


func test_carry() -> void:
	var r := fresh("carry")
	save(r, "a.txt", "1\n2\n3\n", "Base")
	var two := base_dir.path_join("carry two")
	Trees.add(r, two, "side", "HEAD")
	var b := Trees.at(two)
	put(r, "a.txt", "1\n2\nthree\n")
	put(r, "sub/new.txt", "n\n")
	check("copy", Trees.carry(r.path, b.path, false).ok and read(b, "a.txt") == "1\n2\nthree\n" and read(b, "sub/new.txt") == "n\n")
	check("copy leaves the source", read(r, "a.txt") == "1\n2\nthree\n")
	check("existing new file blocks", not Trees.carry(r.path, b.path, false).ok)
	b.stage(["a.txt", "sub/new.txt"])
	b.commit("On side")
	var c := Trees.compare(r, "main", "side")
	check("compare", c.files.size() == 2 and c.only_b == 1 and c.only_a == 0, c)
	put(b, "a.txt", "one\n2\nthree\n")
	b.git(["checkout", "-q", "-B", "side2"])
	r.git(["checkout", "-q", "--", "a.txt"])
	var m := Trees.carry(b.path, r.path, true)
	check("overlap keeps the original", m.get("conflicted", false) == false or read(b, "a.txt") == "one\n2\nthree\n", m)
	check("snapshots kept on both sides", r.snapshots().size() >= 2)


## A background refresh must never make a change fail by holding Git's index lock.
func test_refresh_during_changes() -> void:
	var r := fresh("race")
	for i in 300:
		put(r, "many/%d.txt" % i, "x\n")
	r.stage(["many"])
	r.commit("Many files")
	var stop := [false]
	var readers := []
	for n in 3:
		var t := Thread.new()
		t.start(func():
			while not stop[0]:
				r.status())
		readers.append(t)
	var problems := []
	for i in 60:
		for k in 300:
			if k % 10 == i % 10:
				put(r, "many/%d.txt" % k, "%d\n" % i)
		for step in [r.stage(["many"]), r.unstage(["many"])]:
			if not step.ok:
				problems.append(step.err)
	stop[0] = true
	for t in readers:
		t.wait_to_finish()
	check("changes work during a refresh", problems.is_empty(), "%d failed, first: %s" % [problems.size(), problems[0].left(200) if problems.size() else ""])


func test_remote() -> void:
	var r := fresh("net")
	save(r, "a.txt", "1\n", "One")
	check("no remote explained", not r.fetch().ok and not r.push_target().ok)
	var server := base_dir.path_join("server.git")
	Git.run(base_dir, ["init", "-q", "--bare", "-b", "main", server])
	r.git(["remote", "add", "origin", server])
	var t := r.push_target()
	check("first push is a publish", t.ok and t.fresh and t.remote == "origin" and t.branch == "main", t)
	check("push", r.push(t).ok and r.status().upstream == "origin/main")
	check("then not a publish", not r.push_target().fresh)
	save(r, "a.txt", "2\n", "Two")
	check("ahead counted", r.status().ahead == 1 and r.status().behind == 0, r.status())
	r.push(r.push_target())
	var other := base_dir.path_join("other")
	Git.run(base_dir, ["clone", "-q", server, other])
	var o := Repo.new()
	o.open(other)
	for kv in [["user.name", "O"], ["user.email", "o@example.com"], ["commit.gpgsign", "false"]]:
		o.git(["config", kv[0], kv[1]])
	save(o, "b.txt", "theirs\n", "Theirs")
	check("other pushes", o.push(o.push_target()).ok)
	var tip: String = o.status().oid
	save(r, "a.txt", "3\n", "Three")
	var p := r.push(r.push_target())
	check("rejected push explained", not p.ok and "Nothing was pushed" in p.err, p)
	check("server keeps their commit", Git.run(server, ["rev-parse", "main"]).out.strip_edges() == tip)
	var mine: String = r.status().oid
	var f := r.fetch()
	check("fetch reports news", f.ok and "1 new commit" in f.out, f)
	check("fetch leaves the branch alone", r.status().oid == mine and r.status().behind == 1)
	check("rebase onto remote, then push", r.rebase("origin/main").ok and r.push(r.push_target()).ok and r.status().ahead == 0)
	r.create_branch("side/way", "HEAD", true)
	check("new branch publishes under its name", r.push_target().fresh and r.push(r.push_target()).ok
		and Git.run(server, ["show-ref", "--verify", "refs/heads/side/way"]).ok)
	r.git(["remote", "set-url", "origin", base_dir.path_join("gone.git")])
	check("missing server fails with a message", not r.fetch().ok and r.fetch().err != "")
	r.git(["checkout", "-q", "--detach"])
	check("detached explained", not r.push_target().ok)
