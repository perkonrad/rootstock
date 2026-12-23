extends VBoxContainer

const Look := preload("res://ui/look.gd")
const Trees := preload("res://src/worktrees.gd")
const Repo := preload("res://src/git_repo.gd")
const Map := preload("res://ui/worktree_map.gd")
const DiffView := preload("res://ui/diff_view.gd")

var app
var map := Map.new()
var mode := CheckButton.new()
var share_button: Button
var panel := VBoxContainer.new()
var data := {}
var selected := ""
var loading := false
var stale := false


func _init(main) -> void:
	app = main
	name = "Worktrees"
	add_theme_constant_override("separation", 10)
	mode.text = "Shared submodules"
	mode.tooltip_text = "Keep one local copy of each submodule and check it out as a worktree wherever it is needed."
	mode.pressed.connect(_mode)
	share_button = Look.button("Share Separate Clones…", _share_all)
	var gap = Control.new()
	gap.size_flags_horizontal = SIZE_EXPAND_FILL
	var pad = MarginContainer.new()
	pad.add_theme_constant_override("margin_top", 8)
	pad.add_child(Look.row([Look.button("New Worktree…", func(): new_tree(""), true), gap, share_button, mode]))
	add_child(pad)
	var scroll = ScrollContainer.new()
	Look.grow(map)
	scroll.add_child(map)
	panel.add_theme_constant_override("separation", 10)
	panel.size_flags_horizontal = SIZE_EXPAND_FILL
	var side = ScrollContainer.new()
	side.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.custom_minimum_size.x = 330
	side.add_child(panel)
	var split = HSplitContainer.new()
	split.add_child(Look.grow(scroll, 2.2))
	split.add_child(Look.grow(side))
	add_child(Look.grow(split))
	add_child(Look.label("Double-click a worktree to open its window. Drag one onto another to compare, merge or carry changes over.", Look.MUTED, 13, true))
	map.chosen.connect(func(p):
		selected = p
		_render())
	map.opened.connect(func(p): app.hub.open_window(p))
	map.context.connect(func(p):
		var t = _tree(p)
		if t.missing:
			return
		var items = [["Open Window", func(): app.hub.open_window(p)], ["Show Folder", func(): OS.shell_show_in_file_manager(p)]]
		if not t.primary:
			items.append(["Remove…", func(): _remove(t)])
		app.popup_menu(items, Vector2(DisplayServer.mouse_get_position())))
	map.dropped.connect(func(a, b): app.popup_menu(_pair(a, b), Vector2(DisplayServer.mouse_get_position())))


func refresh(_s: Dictionary) -> void:
	if is_visible_in_tree():
		shown()


func shown() -> void:
	if loading:
		stale = true
		return
	loading = true
	var o = await app.job("", func(): return Trees.overview(app.repo))
	loading = false
	if o != null:
		data = o
		_render()
	if stale:
		stale = false
		shown()


func _tree(path: String) -> Dictionary:
	for t in data.trees:
		if t.path == path:
			return t
	return {}


func _name(t: Dictionary) -> String:
	return t.branch if t.branch != "" else t.path.get_file()


func _render() -> void:
	if _tree(selected).is_empty():
		selected = app.repo.path if not _tree(app.repo.path).is_empty() else data.trees[0].path
	map.show_map(data, selected)
	mode.set_pressed_no_signal(data.shared)
	mode.visible = not data.stores.is_empty() or data.shared
	share_button.visible = data.shared and data.stores.any(func(s): return s.separate > 0)
	Look.clear(panel)
	var t = _tree(selected)
	panel.add_child(Look.label(_name(t), Look.INK, 18, true))
	panel.add_child(Look.label(t.path, Look.MUTED, 12, true))
	if t.missing:
		panel.add_child(Look.label("This folder was moved or deleted outside Git. Its branch is still safe.", Look.BAD, 14, true))
		panel.add_child(Look.button("Forget This Worktree", func(): app.act("Removing", func(): return Trees.remove(app.repo, t.path), "Removed from the list.")))
		return
	var top = HFlowContainer.new()
	if not t.current:
		top.add_child(Look.button("Open Window", func(): app.hub.open_window(t.path), true))
	top.add_child(Look.button("Show Folder", func(): OS.shell_show_in_file_manager(t.path)))
	if not t.primary:
		top.add_child(Look.button("Remove…", func(): _remove(t)))
	panel.add_child(top)
	var others = data.trees.filter(func(o): return o.path != t.path and not o.missing)
	if not others.is_empty():
		panel.add_child(Look.label("With another worktree", Look.MUTED, 13))
		var choice = OptionButton.new()
		choice.clip_text = true
		for o in others:
			choice.add_item("%s  (%s)" % [_name(o), o.path.get_file()])
		panel.add_child(choice)
		var box = Look.column([], 6)
		panel.add_child(box)
		var fill = func(i):
			Look.clear(box)
			for item in _pair(others[i].path, t.path):
				var b = Look.button(item[0], item[1])
				b.alignment = HORIZONTAL_ALIGNMENT_LEFT
				b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				b.tooltip_text = item[0]
				box.add_child(b)
		choice.item_selected.connect(fill)
		fill.call(0)
	if t.subs.is_empty():
		return
	panel.add_child(Look.label("Submodules", Look.MUTED, 13))
	if not data.shared:
		panel.add_child(Look.label("Switch on Shared submodules to use one local copy in every worktree.", Look.MUTED, 13, true))
	for s in t.subs:
		var store = data.stores.filter(func(x): return x.name == s.name)[0]
		var line = Look.row([Look.label(s.path, Look.INK, 14, true)])
		if s.state != "absent":
			line.add_child(Look.button("Open", func(): app.hub.open_window(t.path.path_join(s.path))))
		if data.shared and s.state == "separate":
			line.add_child(Look.button("Share", func(): _share(t, s)))
		elif data.shared and s.state == "absent" and not store.exists:
			line.add_child(Look.button("Download Once…", func(): _download(s)))
		panel.add_child(line)
	if data.shared and t.subs.any(func(s): return s.state == "absent"):
		panel.add_child(Look.button("Set Up Missing Submodules", func(): app.act("Setting up", func(): return Trees.set_up(app.repo, t.path), "Done.")))
	if t.subs.any(func(s): return s.state != "absent" and s.head != s.recorded):
		panel.add_child(Look.button("Match Recorded Commits", func(): app.act("Matching", func(): return Trees.match_recorded(app.repo, t.path)), false,
			"Move each clean submodule to the commit this worktree records"))


## What can be done from worktree a towards worktree b.
func _pair(a: String, b: String) -> Array:
	var from = _tree(a)
	var to = _tree(b)
	var ref = from.branch if from.branch != "" else from.oid
	return [
		["Compare %s with %s" % [_name(to), _name(from)], func(): _compare(to, from)],
		["Merge %s into %s" % [_name(from), _name(to)], func(): _merge(ref, from, to)],
		["Copy Uncommitted Changes from %s" % _name(from), func(): _carry(from, to, false)],
		["Move Uncommitted Changes from %s" % _name(from), func(): _carry(from, to, true)],
	]


func _merge(ref: String, from: Dictionary, to: Dictionary) -> void:
	if not await app.confirm("Merge into %s?" % _name(to), "Brings the commits on %s into %s, in the folder %s." % [_name(from), _name(to), to.path.get_file()], "Merge"):
		return
	await app.act("Merging", func(): return Trees.at(to.path).merge(ref), "Merged.")
	_if_conflicts(to.path)


func _carry(from: Dictionary, to: Dictionary, move: bool) -> void:
	var word = "Move" if move else "Copy"
	if move and not await app.confirm("%s changes?" % word, "%s every uncommitted change, including new files, from %s to %s.\n\nSnapshots of both are saved in Recovery first." % [word, _name(from), _name(to)], word):
		return
	await app.act("Carrying changes over", func(): return Trees.carry(from.path, to.path, move))
	_if_conflicts(to.path)


func _if_conflicts(path: String) -> void:
	var st = await app.job("", func(): return Trees.at(path).status())
	if st != null and st.ok and not st.conflicts.is_empty():
		app.hub.open_window(path, "Conflicts")


func _compare(a: Dictionary, b: Dictionary) -> void:
	var c = await app.job("", func(): return Trees.compare(app.repo, a.oid, b.oid))
	var w = Window.new()
	w.title = "%s compared with %s" % [_name(a), _name(b)]
	app.hub._size_window(w, Vector2(1000, 680))
	w.theme = app.hub.theme
	var list = ItemList.new()
	list.custom_minimum_size.x = 280
	var diff = DiffView.new()
	var show = func(i):
		diff.show_diff(await app.job("", func(): return Trees.compare_diff(app.repo, a.oid, b.oid, c.files[i].path)))
	for f in c.files:
		var n = list.add_item("%s   %s" % [Look.code_word(f.code), f.path])
		list.set_item_custom_fg_color(n, Look.code_color(f.code))
	list.item_selected.connect(show)
	var split = HSplitContainer.new()
	split.add_child(list)
	split.add_child(Look.grow(diff))
	Look.grow(split)
	var body = Look.panel(Look.column([Look.label("Going from %s to %s" % [_name(a), _name(b)], Look.INK, 18, true),
		Look.label("%d commits only on %s, %d only on %s. Uncommitted changes are not included." % [c.only_a, _name(a), c.only_b, _name(b)], Look.MUTED, 13, true),
		split]), Look.BG, 14)
	body.set_anchors_preset(PRESET_FULL_RECT)
	w.add_child(body)
	w.close_requested.connect(w.queue_free)
	app.add_child(w)
	w.popup_centered()
	if c.files.is_empty():
		diff.message("The committed files are identical.")
	else:
		list.select(0)
		show.call(0)


func new_tree(branch: String) -> void:
	var base = app.state.worktrees[0].path
	var f = await app.form("New worktree", [["Branch (new or existing)", branch], ["Folder", base + "-" + (branch.replace("/", "-") if branch != "" else "new")]], "Create")
	if f.size() and f[0] != "":
		if not f[1].is_absolute_path():
			app.alert("Choose a full path", "The folder needs to be a full path, such as %s-new." % base)
			return
		if await app.act("Creating worktree", func(): return Trees.add(app.repo, f[1], f[0], "HEAD"), "Created."):
			selected = f[1]
			shown()


func _remove(t: Dictionary) -> void:
	if app.hub.sessions.has(t.path) and app.hub.sessions[t.path].get_window() == app.hub.get_window():
		app.alert("Close it first", "This worktree is open in the main window. Close the project there first.")
		return
	if await app.confirm("Remove this worktree?", "Deletes the folder %s, including ignored files such as build output. The branch and its commits stay." % t.path, "Remove"):
		app.hub.close_window(t.path)
		for s in t.subs:
			app.hub.close_window(t.path.path_join(s.path))
		app.act("Removing", func(): return Trees.remove(app.repo, t.path), "Removed. The branch is still here.")


func _mode() -> void:
	var on = mode.button_pressed
	if on and not await app.confirm("Share submodules between worktrees?", "Each submodule keeps one local copy. Every worktree gets its own checkout of that copy, so commits show up everywhere at once and nothing is cloned twice.\n\nMissing checkouts are filled in now, without using the network. Existing separate clones are left alone until you share them.", "Switch On"):
		mode.set_pressed_no_signal(false)
		return
	app.act("Updating", func(): return Trees.set_shared_mode(app.repo, on), "Shared submodules are off. Existing checkouts stay as they are.")


const SHARE_TEXT := "Its branches and commits are copied into the shared copy, the folder is replaced by a checkout of it, and the old clone goes to the Trash. Stashes and settings made inside the old clone are not moved over."


func _share(t: Dictionary, s: Dictionary) -> void:
	if await app.confirm("Share %s in %s?" % [s.path, _name(t)], SHARE_TEXT, "Share"):
		app.act("Sharing", func(): return Trees.share(app.repo, t.path, s.name))


func _share_all() -> void:
	if await app.confirm("Share every separate clone?", SHARE_TEXT + "\n\nClones with uncommitted, untracked or ignored files are skipped.", "Share All"):
		app.act("Sharing", func(): return Trees.share_all(app.repo))


func _download(s: Dictionary) -> void:
	if await app.confirm("Download %s?" % s.name, "This is the one action here that uses the network. It clones from:\n\n%s\n\nOnly continue if you trust that address. Every worktree will share the result." % s.url, "Download"):
		app.act("Downloading", func():
			var r = Trees.download_first(app.repo, s.name)
			return Trees.set_shared_mode(app.repo, true) if r.ok else r)
