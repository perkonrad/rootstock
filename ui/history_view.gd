extends HSplitContainer

const Look := preload("res://ui/look.gd")
const Graph := preload("res://ui/commit_graph.gd")
const DiffView := preload("res://ui/diff_view.gd")

var app
var graph := Graph.new()
var title := Look.label("", Look.INK, 16, true)
var meta := Look.label("", Look.MUTED, 13, true)
var body := Look.label("", Look.INK, 14, true)
var files := ItemList.new()
var diff := DiffView.new()
var more: Button
var oid := ""
var popup := PopupMenu.new()


func _init(main) -> void:
	app = main
	name = "History"
	more = Look.button("Load Older Commits", func():
		app.limit += 5000
		app.refresh())
	more.hide()
	Look.grow(graph)
	var left := Look.column([graph, more], 4)
	Look.grow(left, 1.7)
	add_child(left)
	files.custom_minimum_size.y = 140
	files.size_flags_vertical = Control.SIZE_EXPAND_FILL
	files.size_flags_stretch_ratio = 0.5
	Look.grow(diff)
	var side := Look.column([title, meta, body, files, diff])
	side.custom_minimum_size.x = 380
	add_child(Look.grow(side))
	add_child(popup)
	graph.picked.connect(_picked)
	graph.menu.connect(_menu)
	graph.opened.connect(func(i):
		if i == -1: app.show_tab("Changes"))
	files.item_selected.connect(_file)
	_empty()


func _empty() -> void:
	oid = ""
	title.text = "Select a commit"
	meta.text = "Right-click one for branch, merge and reset actions."
	body.text = ""
	files.clear()
	files.hide()
	diff.message("")


func refresh(s: Dictionary) -> void:
	var changed := {}
	for group in [s.status.staged, s.status.unstaged, s.status.conflicts]:
		for f in group:
			changed[f.path] = true
	graph.show_commits(s.commits, s.rows, changed.size())
	more.visible = s.commits.size() >= s.limit
	if graph.selected < 0:
		_empty()


func _picked(i: int) -> void:
	if i == -1:
		_empty()
		title.text = "Uncommitted changes"
		meta.text = "Double-click the row, or open the Changes tab, to stage and commit."
		return
	var want: String = graph.commits[i].oid
	oid = want
	var info = await app.job("", func(): return app.repo.commit_info(want))
	if oid != want or info == null or not info.ok:
		return
	var parts: PackedStringArray = info.message.split("\n", true, 1)
	title.text = parts[0]
	meta.text = "%s\n%s   %s" % [info.author, info.date, want.left(10)]
	body.text = parts[1].strip_edges().left(1500) if parts.size() > 1 else ""
	body.visible = body.text != ""
	files.clear()
	files.show()
	for f in info.files:
		var n := files.add_item("%s   %s" % [Look.code_word(f.code), f.path])
		files.set_item_metadata(n, f)
		files.set_item_custom_fg_color(n, Look.code_color(f.code))
		files.set_item_tooltip(n, f.path)
	if info.files.is_empty():
		diff.message("This commit changes no files.")
	else:
		files.select(0)
		_file(0)


func _file(n: int) -> void:
	var want := oid
	var f: Dictionary = files.get_item_metadata(n)
	var d = await app.job("", func(): return app.repo.commit_diff(want, f))
	if d != null and oid == want and files.is_selected(n):
		diff.show_diff(d)


func _menu(i: int, at: Vector2) -> void:
	var c: Dictionary = graph.commits[i]
	var head: String = app.state.status.head
	var acts := []
	popup.prefer_native_menu = app.hub.native_menus
	popup.clear()
	var add := func(text: String, act: Callable):
		popup.add_item(text, acts.size())
		acts.append(act)
	for r in c.refs:
		if r.kind == "heads" and not r.current:
			var b: String = r.name
			add.call("Switch to %s" % b, func(): app.switch_to(b))
			if head != "(detached)":
				add.call("Merge %s into %s" % [b, head], func(): app.merge(b))
				add.call("Rebase %s onto %s" % [head, b], func(): app.rebase(b))
		elif r.kind == "remotes" and head != "(detached)":
			var far: String = r.name
			add.call("Merge %s into %s" % [far, head], func(): app.merge(far))
			add.call("Rebase %s onto %s" % [head, far], func(): app.rebase(far))
	if popup.item_count > 0:
		popup.add_separator()
		acts.append(null)
	add.call("Create Branch Here…", func(): app.new_branch(c.oid))
	add.call("Create Tag Here…", func(): app.new_tag(c.oid))
	add.call("Cherry-pick onto %s" % head, func(): app.act("Cherry-picking", func(): return app.repo.cherry_pick(c.oid)))
	add.call("Revert This Commit", func(): app.act("Reverting", func(): return app.repo.revert(c.oid)))
	if c.parents.size() > 1:
		for n in 2:
			popup.set_item_disabled(popup.item_count - 1 - n, true)
	popup.add_separator()
	acts.append(null)
	add.call("Reset %s Here, Keep Changes" % head, func(): app.reset(c.oid, "mixed"))
	add.call("Reset %s Here, Discard Changes…" % head, func(): app.reset(c.oid, "hard"))
	add.call("Copy Commit ID", func(): DisplayServer.clipboard_set(c.oid))
	for conn in popup.id_pressed.get_connections():
		popup.id_pressed.disconnect(conn.callable)
	popup.id_pressed.connect(func(id): acts[id].call())
	popup.position = Vector2i(at)
	popup.reset_size()
	popup.popup()
