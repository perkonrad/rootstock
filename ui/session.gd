extends PanelContainer
## One repository folder: toolbar, sidebar and tabs. Used in the main window and in extra ones.

const Look := preload("res://ui/look.gd")
const Views := [preload("res://ui/changes_view.gd"), preload("res://ui/history_view.gd"),
	preload("res://ui/worktree_view.gd"), preload("res://ui/conflict_view.gd"),
	preload("res://ui/upkeep_view.gd"), preload("res://ui/recovery_view.gd")]

var hub
var repo
var state := {}
var limit := 2000
var tabs := TabContainer.new()
var side := Tree.new()
var title := Look.label("", Look.INK, 18)
var where := Look.label("", Look.ACCENT, 14)
var status := Look.label("", Look.MUTED, 13)
var banner := PanelContainer.new()
var banner_text := Look.label("", Look.INK, 14, true)
var go_on: Button
var pop_button: Button
var fetch_button: Button
var push_button: Button
var refreshing := false
var again := false
var asking := false
var menu := PopupMenu.new()


func _init(owner_hub, r) -> void:
	hub = owner_hub
	repo = r


func _ready() -> void:
	add_theme_stylebox_override("panel", Look.box(Look.BG, 10, 0))
	title.text = repo.path.get_file()
	title.tooltip_text = repo.path
	title.mouse_filter = MOUSE_FILTER_PASS
	get_window().title = "%s" % repo.path.get_file()
	pop_button = Look.button("Pop Stash", func(): stash_do("pop", state.stashes[0]), false, "Bring back the newest stash and remove it from the list")
	fetch_button = Look.button("Fetch", fetch, false, "Check the server for new commits. Your branches and files are not touched.")
	push_button = Look.button("Push", push, false, "Send this branch's commits to the server")
	var gap = Control.new()
	gap.size_flags_horizontal = SIZE_EXPAND_FILL
	var bar = Look.row([Look.button("☰", toggle_side, false, "Hide or show the sidebar"), title, where, gap, fetch_button, push_button, Look.button("New Branch", func(): new_branch("HEAD")),
		Look.button("Stash", _stash), pop_button, hub.look_button(), hub.zoom_control()])
	go_on = Look.button("Continue", func(): act("Continuing", func(): return repo.operation_do("continue"), "Finished."), true)
	banner.add_theme_stylebox_override("panel", Look.box(Look.RAISED, 10, 5, Look.ACCENT))
	banner.add_child(Look.row([banner_text, Look.button("Resolve", func(): show_tab("Conflicts")), go_on,
		Look.button("Abort…", abort)]))
	banner.hide()
	side.hide_root = true
	side.custom_minimum_size.x = 220
	side.allow_rmb_select = true
	side.item_activated.connect(_side_open)
	side.item_selected.connect(_side_pick)
	side.item_mouse_selected.connect(func(at, button):
		if button == MOUSE_BUTTON_RIGHT:
			_side_menu(side.get_screen_transform() * at))
	for v in Views:
		tabs.add_child(v.new(self))
	tabs.tab_changed.connect(func(_i): _show_current())
	Look.grow(tabs)
	var split = HSplitContainer.new()
	split.add_child(side)
	split.add_child(tabs)
	Look.grow(split)
	status.clip_text = true
	add_child(Look.column([bar, banner, split, status], 10))
	add_child(menu)
	refresh()


func _input(e: InputEvent) -> void:
	if get_window() != hub.get_window() and hub.zoom_key(e):
		get_viewport().set_input_as_handled()


# --- Running things ----------------------------------------------------------

## Runs blocking work on a worker thread and returns its result.
func job(_label: String, work: Callable) -> Variant:
	return await hub.run_job(work)


## Runs one change. Returns true when it succeeded without conflicts.
func act(label: String, work: Callable, done := "") -> bool:
	if hub.busy:
		say("Wait for the current action to finish.")
		return false
	hub.busy = true
	say(label + "…")
	var r = await job(label, work)
	hub.busy = false
	if r == null:
		r = {"ok": false, "err": "Something went wrong inside Rootstock. Check the repository before continuing.", "out": ""}
	var conflicted = r.get("conflicted", false)
	if conflicted:
		say(r.out if not r.has("bytes") or r.out.begins_with("The changes") else "Some files conflict. Resolve them, then continue.")
	elif r.ok:
		say(r.out if not r.has("bytes") and r.out != "" else done)
	else:
		say("That didn't work.")
		alert(label + " didn't work", r.err if r.err != "" else r.out)
	hub.refresh_all()
	return r.ok and not conflicted


func refresh() -> void:
	if refreshing:
		again = true
		return
	refreshing = true
	var s = await job("", func(): return repo.snapshot(limit))
	refreshing = false
	if s == null or not s.ok:
		say("This folder can't be read as a repository right now. " + (s.err if s else ""))
	else:
		state = s
		_update()
	if again:
		again = false
		refresh()


func _update() -> void:
	var st = state.status
	where.text = "detached at %s" % st.oid.left(8) if st.head == "(detached)" else st.head
	if st.ahead > 0:
		where.text += "   ↑%d" % st.ahead
	if st.behind > 0:
		where.text += "   ↓%d" % st.behind
	where.tooltip_text = "%d to push, %d to bring in from %s" % [st.ahead, st.behind, st.upstream] if st.upstream != "" else ""
	where.mouse_filter = MOUSE_FILTER_PASS
	fetch_button.disabled = state.remotes.is_empty()
	push_button.disabled = not can_push()
	push_button.text = "Push" if st.ahead == 0 else "Push %d" % st.ahead
	pop_button.disabled = state.stashes.is_empty()
	var n = st.conflicts.size()
	banner.visible = state.operation != "" or n > 0
	banner_text.text = "%s in progress. %s" % [state.operation.capitalize() if state.operation != "" else "Applying changes",
		"%d %s to resolve." % [n, "file" if n == 1 else "files"] if n > 0 else "All conflicts are resolved."]
	go_on.visible = state.operation != ""
	go_on.disabled = n > 0
	if hub.retheme_later:
		hub._theme_changed.call_deferred()
	hub.menus.update()
	_fill_side()
	for v in tabs.get_children():
		v.refresh(state)
	for i in tabs.get_tab_count():
		var name_ = tabs.get_tab_control(i).name
		if name_ == "Changes":
			var c = st.staged.size() + st.unstaged.size()
			tabs.set_tab_title(i, "Changes" if c == 0 else "Changes (%d)" % c)
		elif name_ == "Conflicts":
			tabs.set_tab_title(i, "Conflicts" if n == 0 else "Conflicts (%d)" % n)


func _show_current() -> void:
	var v = tabs.get_current_tab_control()
	if v.has_method("shown") and not state.is_empty():
		v.shown()


func abort() -> void:
	if await confirm("Abort the %s?" % state.operation, "Your files go back to how they were before it started. Conflict choices made so far are lost.", "Abort"):
		act("Aborting", func(): return repo.operation_do("abort"), "Back to where you started.")


func toggle_side() -> void:
	side.visible = not side.visible


func has_unsaved_choices() -> bool:
	return not state.is_empty() and not state.status.conflicts.is_empty()


## Keeps the open tab and a half-written message when the window is rebuilt.
func take_over(old) -> void:
	tabs.current_tab = old.tabs.current_tab
	tabs.get_child(0).message.text = old.tabs.get_child(0).message.text
	side.visible = old.side.visible


func show_tab(tab: String) -> void:
	for i in tabs.get_tab_count():
		if tabs.get_tab_control(i).name == tab:
			tabs.current_tab = i


func say(text: String) -> void:
	status.text = text.replace("\n", " ")


# --- Dialogs -----------------------------------------------------------------

func _ask(d: AcceptDialog) -> bool:
	while asking:   # one dialog at a time
		await Engine.get_main_loop().process_frame
	asking = true
	d.get_ok_button().theme_type_variation = "Primary"
	add_child(d)
	d.popup_centered()
	var answer = []
	d.confirmed.connect(func(): answer.append(true))
	d.canceled.connect(func(): answer.append(false))
	while answer.is_empty():
		await Engine.get_main_loop().process_frame
	asking = false
	d.queue_free()
	return answer[0]


func alert(heading: String, text: String) -> void:
	var d = AcceptDialog.new()
	d.title = heading
	d.dialog_text = text.left(1800)
	d.dialog_autowrap = true
	d.min_size = Vector2i(520, 160)
	_ask(d)


func confirm(heading: String, text: String, ok: String) -> bool:
	var d = ConfirmationDialog.new()
	d.title = heading
	d.dialog_text = text
	d.dialog_autowrap = true
	d.ok_button_text = ok
	d.min_size = Vector2i(520, 180)
	return await _ask(d)


## fields: [[label, initial text or bool]]. Returns the values, or [] if cancelled.
func form(heading: String, fields: Array, ok: String) -> Array:
	var d = ConfirmationDialog.new()
	d.title = heading
	d.ok_button_text = ok
	d.min_size = Vector2i(480, 120)
	var inputs = []
	var box = Look.column([])
	for f in fields:
		if f[1] is bool:
			var c = CheckBox.new()
			c.text = f[0]
			c.button_pressed = f[1]
			box.add_child(c)
			inputs.append(c)
		else:
			var e = LineEdit.new()
			e.text = f[1]
			box.add_child(Look.label(f[0], Look.MUTED, 13))
			box.add_child(e)
			inputs.append(e)
			d.register_text_enter(e)
	d.add_child(box)
	d.about_to_popup.connect(func(): inputs[0].grab_focus.call_deferred())
	if not await _ask(d):
		return []
	return inputs.map(func(i): return i.button_pressed if i is CheckBox else i.text.strip_edges())


func popup_menu(items: Array, at: Vector2) -> void:
	menu.prefer_native_menu = hub.native_menus
	menu.clear()
	for c in menu.id_pressed.get_connections():
		menu.id_pressed.disconnect(c.callable)
	for i in items.size():
		menu.add_item(items[i][0], i)
	menu.id_pressed.connect(func(i): items[i][1].call())
	menu.position = Vector2i(at)
	menu.reset_size()
	menu.popup()


# --- Actions shared by several screens ---------------------------------------

func new_branch(at: String) -> void:
	var f = await form("New branch", [["Name", ""], ["Switch to it", true]], "Create")
	if f.size() and f[0] != "":
		act("Creating branch", func(): return repo.create_branch(f[0], at, f[1]), "Created %s." % f[0])


func new_tag(at: String) -> void:
	var f = await form("New tag", [["Name", ""], ["Message (optional)", ""]], "Create")
	if f.size() and f[0] != "":
		act("Creating tag", func(): return repo.create_tag(f[0], at, f[1]), "Created %s." % f[0])


func can_push() -> bool:
	return not state.remotes.is_empty() and state.status.head != "(detached)" and state.operation == "" and not state.commits.is_empty()


func fetch() -> void:
	act("Fetching", func(): return repo.fetch())


func push() -> void:
	var t = await job("", func(): return repo.push_target())
	if t == null or not t.ok:
		alert("Can't push yet", t.err if t else "")
		return
	if t.fresh and not await confirm("Publish %s?" % t.branch, "This creates the branch %s on %s. Anyone with access to that server can see it." % [t.branch, t.remote], "Publish"):
		return
	act("Pushing", func(): return repo.push(t))


func switch_to(branch: String) -> void:
	for b in state.branches:
		if b.name == branch and b.worktree != "" and b.worktree != repo.path:
			hub.open_window(b.worktree)
			return
	act("Switching", func(): return repo.switch_branch(branch), "On %s." % branch)


func merge(branch: String) -> void:
	if await act("Merging", func(): return repo.merge(branch), "Merged %s." % branch):
		return
	if state.status.conflicts.size() or repo.operation() != "":
		show_tab("Conflicts")


func rebase(onto: String) -> void:
	if await confirm("Rebase onto %s?" % onto, "This rewrites the commits that are only on %s. Avoid it for commits you have shared." % state.status.head, "Rebase"):
		if not await act("Rebasing", func(): return repo.rebase(onto), "Rebased onto %s." % onto) and repo.operation() != "":
			show_tab("Conflicts")


func reset(oid: String, mode: String) -> void:
	var text = "Moves %s to %s.\n\n" % [state.status.head, oid.left(8)]
	text += "All uncommitted edits to tracked files are discarded. A snapshot is saved in Recovery first." if mode == "hard" else "Your files stay as they are. Later commits become unstaged changes."
	if await confirm("Reset?", text, "Reset"):
		act("Resetting", func(): return repo.reset(oid, mode), "Reset to %s." % oid.left(8))


func stash_do(action: String, stash: Dictionary) -> void:
	act({"pop": "Popping stash", "apply": "Applying stash", "drop": "Deleting stash"}[action],
		func(): return repo.stash_do(action, stash), "Deleted. You can bring it back from Recovery." if action == "drop" else "Done.")


func _stash() -> void:
	var f = await form("Stash changes", [["Message (optional)", ""]], "Stash")
	if f.size():
		act("Stashing", func(): return repo.stash_save(f[0]), "Changes stashed, including new files.")


func _undo() -> void:
	act("Undoing", func(): return repo.undo_commit(), "Commit undone. Its changes are staged, and the commit is still listed in Recovery.")


# --- Sidebar -----------------------------------------------------------------

func _fill_side() -> void:
	var closed = {}
	if side.get_root():
		for g in side.get_root().get_children():
			closed[g.get_metadata(0).name] = g.collapsed
	side.clear()
	var top = side.create_item()
	var group = func(text: String, items: Array, make: Callable):
		var g = side.create_item(top)
		g.set_text(0, "%s  %d" % [text, items.size()])
		g.set_custom_color(0, Look.MUTED)
		g.set_metadata(0, {"kind": "group", "name": text})
		g.set_selectable(0, false)
		g.collapsed = closed.get(text, false)
		for x in items:
			var i = side.create_item(g)
			make.call(i, x)
	group.call("Branches", state.branches, func(i, b):
		var other = b.worktree != "" and b.worktree != repo.path
		i.set_text(0, ("● " if b.current else "") + b.name + ("   in " + b.worktree.get_file() if other else ""))
		i.set_custom_color(0, Look.GOOD if b.current else (Look.SIDE_A if other else Look.INK))
		i.set_metadata(0, {"kind": "branch", "it": b}))
	group.call("Stashes", state.stashes, func(i, s):
		i.set_text(0, s.text)
		i.set_metadata(0, {"kind": "stash", "it": s}))
	group.call("Tags", state.tags, func(i, t):
		i.set_text(0, t.name)
		i.set_metadata(0, {"kind": "tag", "it": t}))


func _side_pick() -> void:
	var m = side.get_selected().get_metadata(0)
	if m.kind in ["branch", "tag"] and tabs.get_current_tab_control().name == "History":
		tabs.get_current_tab_control().graph.reveal(m.it.oid)


func _side_open() -> void:
	var m = side.get_selected().get_metadata(0)
	if m.kind == "branch" and not m.it.current:
		switch_to(m.it.name)


func _side_menu(at: Vector2) -> void:
	var m = side.get_selected().get_metadata(0)
	var it = m.it
	var head = state.status.head
	match m.kind:
		"branch":
			var list = []
			if not it.current:
				list = [["Switch to %s" % it.name, func(): switch_to(it.name)],
					["Merge into %s" % head, func(): merge(it.name)],
					["Rebase %s onto This" % head, func(): rebase(it.name)]]
			list.append(["Open in a New Worktree…", func():
				show_tab("Worktrees")
				tabs.get_current_tab_control().new_tree(it.name)])
			list.append(["Rename…", func():
				var f = await form("Rename branch", [["Name", it.name]], "Rename")
				if f.size():
					act("Renaming", func(): return repo.rename_branch(it.name, f[0]), "Renamed.")])
			if not it.current:
				list.append(["Delete…", func(): _delete_branch(it)])
			popup_menu(list, at)
		"stash":
			popup_menu([["Apply, Keep in List", func(): stash_do("apply", it)], ["Pop", func(): stash_do("pop", it)],
				["Delete…", func(): stash_do("drop", it)]], at)
		"tag":
			popup_menu([["Create Branch Here…", func(): new_branch(it.oid)], ["Delete…", func():
				if await confirm("Delete tag %s?" % it.name, "The commit it points to is not affected.", "Delete"):
					act("Deleting tag", func(): return repo.delete_tag(it.name), "Deleted.")]], at)


func _delete_branch(b: Dictionary) -> void:
	var merged = await job("", func(): return repo.is_merged(b.name))
	if merged or await confirm("Delete %s?" % b.name, "It has commits that are not in %s.\n\nYou can bring it back from Recovery." % state.status.head, "Delete"):
		act("Deleting branch", func(): return repo.delete_branch(b.name), "Deleted %s. You can bring it back from Recovery." % b.name)
