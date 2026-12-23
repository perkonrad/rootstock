extends SceneTree
## Opens a demo repository, uses each screen and saves pictures. See tests/tour.sh.

var out := OS.get_environment("SHOT_DIR")
var hub


func _initialize() -> void:
	run.call_deferred()


func settle(s = null) -> void:
	for i in 12: await process_frame
	while hub.busy or (s and s.refreshing): await process_frame
	await create_timer(0.25).timeout
	for x in hub.sessions.values():
		for c in x.get_children():
			if c is AcceptDialog and not c is ConfirmationDialog and c.visible:
				print("PROBLEM alert: ", c.title, " / ", c.dialog_text)
				quit(1)


func shot(name: String, w: Window = null) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	(w if w else root).get_texture().get_image().save_png(out.path_join(name + ".png"))


## Presses the OK button of the open dialog.
func ok(s) -> void:
	for i in 6: await process_frame
	for c in s.get_children():
		if c is AcceptDialog and c.visible and not c.is_queued_for_deletion():
			print("dialog: ", c.title)
			c.get_ok_button().pressed.emit()
			return
	print("PROBLEM no dialog")


func click(at: Vector2, button := MOUSE_BUTTON_LEFT, down := true, twice := false) -> void:
	var e = InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = button
	e.pressed = down
	e.double_click = twice
	if down: e.button_mask = 1 << (button - 1)
	Input.parse_input_event(e)
	for i in 3: await process_frame


func move(at: Vector2, by: Vector2) -> void:
	var e = InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	e.relative = by
	e.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(e)
	for i in 3: await process_frame


## Real mouse and key events, sent through the window like a person's would be.
func mouse(s, wt) -> void:
	var middle = func(c): return c.get_global_transform_with_canvas() * (c.size / 2) * root.content_scale_factor
	var a = middle.call(wt.map.cards[2])
	var b = middle.call(wt.map.cards[0])
	await click(a)
	await click(a, MOUSE_BUTTON_LEFT, false)
	print("click selects: ", wt.selected.get_file())
	a = middle.call(wt.map.cards[2])
	await click(a)
	for k in 8: await move(a.lerp(b, (k + 1) / 8.0), (b - a) / 8)
	await shot("d-dragging")
	await click(b, MOUSE_BUTTON_LEFT, false)
	print("line drawn while dragging, then menu: ", s.menu.visible, " ", s.menu.get_item_text(1) if s.menu.item_count > 1 else "")
	await shot("a-drag-menu", s.menu)
	s.menu.hide()
	await click(a, MOUSE_BUTTON_LEFT, true, true)
	await click(a, MOUSE_BUTTON_LEFT, false)
	await settle(s)
	print("double-click opened: ", hub.sessions.keys().map(func(k): return k.get_file()))
	hub.close_window(wt.data.trees[2].path)
	await settle(s)
	s.show_tab("History")
	await settle(s)
	var g = s.tabs.get_current_tab_control().graph
	var spot = g.get_global_transform_with_canvas() * Vector2(200, 30 * 4 + 15) * root.content_scale_factor
	await click(spot, MOUSE_BUTTON_RIGHT)
	var pop = s.tabs.get_current_tab_control().popup
	print("right-click menu: ", pop.visible, " offset from click ", pop.position - root.position - Vector2i(spot), " size ", pop.size)
	await shot("b-commit-menu", pop)
	pop.hide()
	s.new_branch("HEAD")
	for i in 20: await process_frame
	for c in s.get_children():
		if c is ConfirmationDialog and c.visible:
			await shot("c-dialog", c)
			c.get_cancel_button().pressed.emit()
	for i in 20: await process_frame
	var z = hub.zoom
	var e = InputEventKey.new()
	e.keycode = KEY_EQUAL
	e.pressed = true
	e.meta_pressed = OS.get_name() == "macOS"
	e.ctrl_pressed = not e.meta_pressed
	Input.parse_input_event(e)
	for i in 5: await process_frame
	print("dialogs left ", s.get_children().filter(func(c): return c is AcceptDialog).size(), ", focused ", root.has_focus())
	print("zoom key: ", z, " to ", hub.zoom)
	hub.change_zoom(0)
	s.show_tab("Worktrees")
	await settle(s)
	await shot("4-worktrees-shared")


func run() -> void:
	OS.low_processor_usage_mode = false
	hub = load("res://main.tscn").instantiate()
	hub.native_menus = false
	hub.settings = "user://tour-recent.json"
	root.add_child(hub)
	await process_frame
	await shot("0-home")
	var demo := OS.get_environment("DEMO")
	hub.open_main(demo + "/garden")
	var s = hub.sessions.values()[0]
	await settle(s)
	s.show_tab("Changes")
	var ch = s.tabs.get_current_tab_control()
	ch.unstaged.select(0)
	ch._show(ch.unstaged, false)
	await settle(s)
	await shot("1-changes")
	var before = s.state.status.staged.size()
	ch.diff.hunk_action.emit(0)
	await settle(s)
	print("hunk staged: ", s.state.status.staged.size() - before)
	s.show_tab("History")
	var hi = s.tabs.get_current_tab_control()
	hi.graph._select(1)
	await settle(s)
	await shot("2-history")
	s.show_tab("Worktrees")
	await settle(s)
	await shot("3-worktrees-off")
	var wt = s.tabs.get_current_tab_control()
	wt.mode.button_pressed = true
	wt._mode()
	await ok(s)
	await settle(s)
	print("status: ", s.status.text)
	wt._share_all()
	await ok(s)
	await settle(s)
	print("status: ", s.status.text)
	wt.selected = wt.data.trees[1].path
	wt._render()
	await settle(s)
	await shot("4-worktrees-shared")
	await mouse(s, wt)
	wt._compare(wt.data.trees[0], wt.data.trees[1])
	await settle(s)
	for c in s.get_children():
		if c is Window and c.visible and "compared" in c.title:
			await shot("5-compare", c)
			c.queue_free()
	var other = hub.open_window(wt.data.trees[1].path)
	await settle(other)
	other.hub.change_zoom(1)
	await settle(other)
	print("scale ", hub.ui_scale(), " applied to all: ", root.content_scale_factor == other.get_window().content_scale_factor)
	hub.change_zoom(0)
	print("windows: ", hub.sessions.size(), " second is ", other.repo.path.get_file())
	wt._carry(wt.data.trees[0], wt.data.trees[1], true)
	await ok(s)
	await settle(other)
	print("moved: first has ", s.state.status.unstaged.size() + s.state.status.staged.size(), ", second has ", other.state.status.unstaged.size() + other.state.status.staged.size(), "  ", s.status.text)
	other.show_tab("Changes")
	await settle(other)
	await shot("6-second-window", other.get_window())
	s.merge("clash")
	await settle(s)
	var co = s.tabs.get_current_tab_control()
	print("tab after conflict: ", co.name, " cards ", co.cards.size())
	co.model.choose(co.cards[0].index, "b")
	co._sync(co.cards[0])
	await settle(s)
	await shot("7-conflict")
	co._all("a")
	co._save()
	await settle(s)
	await s.act("Continuing", func(): return s.repo.operation_do("continue"), "Finished.")
	await settle(s)
	print("operation left: '", s.state.operation, "' top commit parents ", s.state.commits[0].parents.size())
	s.show_tab("Upkeep")
	await settle(s)
	s.tabs.get_current_tab_control()._large()
	await settle(s)
	await shot("8-upkeep")
	s.show_tab("Recovery")
	await settle(s)
	await shot("9-recovery")
	print("native menu bar: ", hub.menus.is_native_menu())
	for m in hub.menus.get_children():
		if m is PopupMenu:
			print("  ", m.name, ": ", range(m.item_count).map(func(i): return m.get_item_text(i) + (" (off)" if m.is_item_disabled(i) else "")))
	print("system order: ", range(NativeMenu.get_item_count(NativeMenu.get_system_menu(1))).map(func(i): return NativeMenu.get_item_text(NativeMenu.get_system_menu(1), i)))
	s.tabs.get_child(0).message.text = "half a message"
	hub._theme_changed()
	s = hub.sessions[s.repo.path]
	await settle(s)
	print("appearance change keeps the message and tab: ", s.tabs.get_child(0).message.text, ", ", s.tabs.get_current_tab_control().name)
	var look = load("res://ui/look.gd")
	look.use_appearance(false)
	hub.theme = look.theme()
	hub.sessions.clear()
	hub.open_main(demo + "/garden")
	s = hub.sessions.values()[0]
	await settle(s)
	for t in ["Changes", "History", "Worktrees"]:
		s.show_tab(t)
		await settle(s)
		await shot("light-" + t)
	hub._quit()
