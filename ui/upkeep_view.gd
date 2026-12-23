extends ScrollContainer

const Look := preload("res://ui/look.gd")

var app
var body := VBoxContainer.new()
var results := VBoxContainer.new()
var health := {}
var loading := false


func _init(main) -> void:
	app = main
	name = "Upkeep"
	horizontal_scroll_mode = SCROLL_MODE_DISABLED
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	results.add_theme_constant_override("separation", 6)
	add_child(Look.grow(Look.column([body, results], 14)))


func refresh(_s: Dictionary) -> void:
	if is_visible_in_tree():
		shown()


func shown() -> void:
	if loading:
		return
	loading = true
	var h = await app.job("", func(): return app.repo.health())
	loading = false
	if h != null:
		health = h
		_render()


func _entry(heading: String, text: String, buttons: Array, color := Look.INK) -> void:
	var words = Look.column([Look.label(heading, color, 16, true), Look.label(text, Look.MUTED, 13, true)], 2)
	words.size_flags_horizontal = SIZE_EXPAND_FILL
	body.add_child(Look.panel(Look.row([words] + buttons), Look.PANEL, 14))


func _render() -> void:
	Look.clear(body)
	var h = health
	if h.name == "" or h.email == "":
		_entry("Your name or email isn't set", "Git needs both before it can commit.", [Look.button("Set…", _identity)], Look.BAD)
	_entry("%s on disk" % Look.bytes((h.loose_kb + h.pack_kb) * 1024),
		"%d objects: %d loose, the rest in %d %s." % [h.objects, h.loose, h.packs, "pack" if h.packs == 1 else "packs"],
		[Look.button("Tidy", func():
			app.act("Tidying", func(): return app.repo.tidy(), "Tidied. Recent unreachable commits were kept."), true,
			"Packs objects and removes unreachable ones past Git's normal grace period")])
	_entry("Check for damage", "Reads every object and reports missing or corrupt ones. Changes nothing.",
		[Look.button("Verify", func(): app.act("Verifying", func(): return app.repo.verify(), "No problems found."))])
	_entry("No merged branches" if h.merged.is_empty() else "%d merged %s" % [h.merged.size(), "branch" if h.merged.size() == 1 else "branches"],
		"Already fully in %s: %s" % [h.base, ", ".join(h.merged.slice(0, 8).map(func(b): return b.name))] if not h.merged.is_empty()
		else "Every other branch has work that isn't in %s, or is in use by a worktree." % h.base,
		[Look.button("Clean Up…", _clean)] if not h.merged.is_empty() else [])
	_entry("Large files", "Finds the biggest files anywhere in history, including deleted ones.", [Look.button("Find", _large)])
	_entry("Backup", "Saves every branch and tag into one file that Git can clone from. Uncommitted changes are not included.",
		[Look.button("Save Backup…", _backup)])
	_entry("No safety snapshots" if h.snapshots == 0 else "%d safety %s" % [h.snapshots, "snapshot" if h.snapshots == 1 else "snapshots"], "Kept so that discarded work can be restored. They hold on to disk space.",
		[Look.button("Remove Older than 30 Days", func():
			if await app.confirm("Remove old snapshots?", "Snapshots older than 30 days can no longer be restored after this.", "Remove"):
				app.act("Removing", func(): return app.repo.clear_snapshots(30)))] if h.snapshots > 0 else [])
	if h.missing_worktrees > 0:
		_entry("%d missing worktrees" % h.missing_worktrees, "Their folders were moved or deleted. Tidy clears them from the list.", [], Look.ACCENT)


func _identity() -> void:
	var f = await app.form("Who is committing?", [["Name", health.name], ["Email", health.email]], "Save")
	if f.size():
		app.act("Saving", func():
			var r = app.repo.git(["config", "--local", "user.name", f[0]])
			return app.repo.git(["config", "--local", "user.email", f[1]]) if r.ok else r, "Saved for this project.")


func _clean() -> void:
	var names = health.merged.map(func(b): return b.name)
	var base = health.base
	var picks = await app.form("Delete merged branches", names.map(func(n): return [n, true]), "Delete")
	var chosen = []
	for i in picks.size():
		if picks[i]:
			chosen.append(names[i])
	if not chosen.is_empty():
		app.act("Deleting", func(): return app.repo.delete_merged(chosen, base))


func _large() -> void:
	app.say("Looking through history…")
	var list = await app.job("", func(): return app.repo.large_files())
	Look.clear(results)
	results.add_child(Look.label("Largest files in history", Look.INK, 16))
	for f in list:
		var size_label = Look.label(Look.bytes(f.size), Look.ACCENT)
		size_label.custom_minimum_size.x = 100
		results.add_child(Look.row([size_label, Look.label(f.path if f.path != "" else "%s, not in any branch" % f.oid.left(10), Look.INK, 14, true)]))
	app.say("")


func _backup() -> void:
	var d = FileDialog.new()
	d.use_native_dialog = true
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	d.filters = PackedStringArray(["*.bundle ; Git bundle"])
	d.current_file = "%s-%s.bundle" % [app.repo.path.get_file(), Time.get_date_string_from_system()]
	add_child(d)
	d.file_selected.connect(func(p):
		d.queue_free()
		app.act("Backing up", func(): return app.repo.backup(p), "Backup saved and checked."))
	d.canceled.connect(d.queue_free)
	d.popup_centered(Vector2i(800, 560))
