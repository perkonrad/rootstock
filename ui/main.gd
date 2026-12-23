extends Control
## The hub: owns every open window and makes sure only one change runs at a time.

const Look := preload("res://ui/look.gd")
const Git := preload("res://src/git_runner.gd")
const Repo := preload("res://src/git_repo.gd")
const Trees := preload("res://src/worktrees.gd")
const Session := preload("res://ui/session.gd")
const Menus := preload("res://ui/menus.gd")

const ZOOM := [0.8, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0, 2.5]

var settings := "user://settings.json"
var zoom := 1.15   # on top of the screen's own scale
var busy := false    # a change is running
var jobs := 0        # background work of any kind, including reading
var sessions := {}   # folder -> session
var recent := []
var page := Control.new()
var menus
var native_menus := true   # the demo tour turns this off to photograph menus
var frame := {}
var appearance := "System"   # or "Light" or "Dark"
var scheme := "Default"
var retheme_later := false
var note := Label.new()


func _ready() -> void:
	set_anchors_preset(PRESET_FULL_RECT)
	DisplayServer.set_system_theme_change_callback(_theme_changed)
	get_tree().auto_accept_quit = false
	Git.locate()
	var saved = JSON.parse_string(FileAccess.get_file_as_string(settings)) if FileAccess.file_exists(settings) else null
	if saved is Dictionary:
		recent = saved.get("recent", [])
		frame = saved.get("frame", {})
		appearance = saved.get("appearance", appearance)
		scheme = saved.get("scheme", scheme)
		zoom = clampf(saved.get("zoom", zoom), ZOOM[0], ZOOM[-1])
	_appearance()
	get_tree().node_added.connect(func(n):
		if n is Window: _scale_window(n))
	_size_window(get_window(), Vector2(1360, 860))
	_scale_window(get_window())
	_restore_frame()
	get_window().dpi_changed.connect(_rescale)
	get_window().files_dropped.connect(func(files): open_main(files[0]))
	get_window().focus_entered.connect(_focused)
	menus = Menus.new(self)
	page.size_flags_vertical = SIZE_EXPAND_FILL
	var all = Look.column([menus, page], 0)
	all.set_anchors_preset(PRESET_FULL_RECT)
	add_child(all)
	show_home()
	var args = OS.get_cmdline_user_args()
	if args.size() > 0 and DirAccess.dir_exists_absolute(args[0]):
		open_main(args[0])


func is_dark() -> bool:
	if appearance != "System":
		return appearance == "Dark"
	return DisplayServer.is_dark_mode() or not DisplayServer.is_dark_mode_supported()


func set_look(new_appearance: String, new_scheme: String) -> void:
	appearance = new_appearance
	scheme = new_scheme
	_store()
	menus.update()
	_theme_changed()
	if retheme_later:
		var s = active()
		if s:
			s.say("The new colours will appear once the open conflicts are resolved.")


func _appearance() -> void:
	Look.use_appearance(is_dark(), scheme)
	RenderingServer.set_default_clear_color(Look.BG)
	theme = Look.theme()


## Rebuilds the open windows in the new appearance, unless that would lose work in progress.
func _theme_changed() -> void:
	if busy or sessions.values().any(func(s): return s.has_unsaved_choices()):
		retheme_later = true
		return
	retheme_later = false
	_appearance()
	for k in sessions.keys():
		var old = sessions[k]
		var s = Session.new(self, old.repo)
		s.set_anchors_preset(PRESET_FULL_RECT)
		var w = old.get_window()
		if w != get_window():
			w.theme = theme
			w.get_child(0).color = Look.BG
		var parent = old.get_parent()
		sessions[k] = s
		parent.add_child(s)
		s.take_over(old)
		parent.remove_child(old)
		old.queue_free()
	if main_session() == null:
		show_home()


func main_session():
	for s in sessions.values():
		if s.is_inside_tree() and s.get_window() == get_window():
			return s
	return null


func focused_window() -> Window:
	for s in sessions.values():
		if s.is_inside_tree() and s.get_window().has_focus():
			return s.get_window()
	return get_window()


## The project that menu commands apply to: the one in the window being used.
func active():
	for s in sessions.values():
		if s.is_inside_tree() and s.get_window().has_focus():
			return s
	return main_session()


## The cached system fonts must go before Godot shuts its text engine down, or quitting crashes.
func _exit_tree() -> void:
	DisplayServer.set_system_theme_change_callback(Callable())
	Look.fonts.clear()


## Lives here because the hub outlasts every window, so the count is always settled.
func run_job(work: Callable) -> Variant:
	var box = []
	jobs += 1
	var id = WorkerThreadPool.add_task(func(): box.append(work.call()))
	while not WorkerThreadPool.is_task_completed(id):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(id)
	jobs -= 1
	return box[0] if box.size() == 1 else null


func close_active() -> void:
	var s = active()
	if busy:
		return
	if s == null:
		_quit()
	elif s.is_inside_tree() and s.get_window() == get_window():
		sessions.erase(s.repo.path)
		show_home()
	else:
		s.get_window().close_requested.emit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_quit()
	elif what == NOTIFICATION_WM_ABOUT:
		_note("Rootstock", "A small Git client for looking after repositories on your own computer.\n\nMade with Godot %s. Git behaviour comes from the git you have installed." % Engine.get_version_info().string)


## Lets running Git commands finish first. Quitting under a background thread can crash.
func _quit() -> void:
	while busy or jobs > 0:
		await get_tree().process_frame
	if get_window().mode == Window.MODE_WINDOWED:
		var w = get_window()
		frame = {"x": w.position.x, "y": w.position.y, "w": w.size.x, "h": w.size.y}
	_store()
	get_tree().quit()


func _restore_frame() -> void:
	var w = get_window()
	if frame.has_all(["x", "y", "w", "h"]):
		var r = Rect2i(frame.x, frame.y, frame.w, frame.h)
		for i in DisplayServer.get_screen_count():
			if DisplayServer.screen_get_usable_rect(i).encloses(r.grow(-40)):
				w.position = r.position
				w.size = r.size.max(w.min_size)
				return
	w.move_to_center()


func _note(heading: String, text: String) -> void:
	var d = AcceptDialog.new()
	d.title = heading
	d.dialog_text = text
	d.dialog_autowrap = true
	d.min_size = Vector2i(480, 160)
	add_child(d)
	d.visibility_changed.connect(func():
		if not d.visible: d.queue_free())
	d.popup_centered()


func show_help() -> void:
	_note("Rootstock Help", "Changes: select files or single hunks, then commit.\nHistory: right-click a commit for branch, merge and reset commands.\nWorktrees: double-click one to open its window, or drag it onto another to work between them.\nConflicts: choose A, B or type the result, then save.\nUpkeep: tidy, verify, back up and clean up.\nRecovery: bring back discarded work and deleted branches.")


# --- Interface size ----------------------------------------------------------

func ui_scale() -> float:
	var screen := get_window().current_screen
	var base := DisplayServer.screen_get_scale(screen)
	if base <= 1.0 and OS.get_name() != "macOS":
		base = clampf(snappedf(DisplayServer.screen_get_dpi(screen) / 96.0, 0.25), 1.0, 3.0)
	return base * zoom


## Every window, menu, dialog and tooltip passes through here as it is created.
func _scale_window(w: Window) -> void:
	var s := ui_scale()
	w.content_scale_factor = s
	if w.min_size != Vector2i.ZERO and not w.has_meta("base_min"):
		w.set_meta("base_min", w.min_size)
	if w.has_meta("base_min"):
		var room := Vector2(DisplayServer.screen_get_usable_rect(get_window().current_screen).size) * 0.95
		w.min_size = Vector2i((Vector2(w.get_meta("base_min")) * s).min(room))


func _size_window(w: Window, wanted: Vector2) -> void:
	w.set_meta("base_min", Vector2i(960, 600))
	var room := Vector2(DisplayServer.screen_get_usable_rect(get_window().current_screen).size) * 0.92
	w.size = Vector2i((wanted * ui_scale()).min(room))


func _rescale() -> void:
	for w in [get_window()] + get_window().find_children("*", "Window", true, false):
		_scale_window(w)
	for l in get_tree().get_nodes_in_group("zoom"):
		l.text = "%d%%" % roundi(zoom * 100)


func change_zoom(step: int) -> void:
	var i := 0
	for k in ZOOM.size():
		if absf(ZOOM[k] - zoom) < absf(ZOOM[i] - zoom):
			i = k
	zoom = 1.15 if step == 0 else ZOOM[clampi(i + step, 0, ZOOM.size() - 1)]
	_rescale()
	_store()


func look_button() -> Button:
	return Look.button("◐", func(): set_look("Light" if is_dark() else "Dark", scheme), false, "Switch between light and dark. More under View.")


func zoom_control() -> Control:
	var l = Look.label("%d%%" % roundi(zoom * 100), Look.MUTED, 13)
	l.add_to_group("zoom")
	return Look.row([Look.button("−", func(): change_zoom(-1), false, "Smaller (Cmd or Ctrl and −)"), l,
		Look.button("+", func(): change_zoom(1), false, "Larger (Cmd or Ctrl and +)")], 6)


## Returns true when the key was a zoom shortcut.
func zoom_key(e: InputEvent) -> bool:
	if not (e is InputEventKey and e.pressed and e.is_command_or_control_pressed()):
		return false
	if e.keycode in [KEY_EQUAL, KEY_PLUS, KEY_KP_ADD] or e.unicode == 43:
		change_zoom(1)
	elif e.keycode in [KEY_MINUS, KEY_KP_SUBTRACT]:
		change_zoom(-1)
	elif e.keycode in [KEY_0, KEY_KP_0]:
		change_zoom(0)
	else:
		return false
	return true


func _input(e: InputEvent) -> void:
	if zoom_key(e):
		get_viewport().set_input_as_handled()


func _store() -> void:
	var f = FileAccess.open(settings, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"recent": recent, "zoom": zoom, "appearance": appearance, "scheme": scheme, "frame": frame}))
		f.close()


func _focused() -> void:
	menus.update()
	if retheme_later:
		_theme_changed()
	for s in sessions.values():
		if s.get_window() == get_window() and not busy:
			s.refresh()


func show_home() -> void:
	Look.clear(page)
	for k in sessions.keys():
		if sessions[k].get_window() == null or sessions[k].get_parent() == null:
			sessions.erase(k)
	var list = Look.column([], 4)
	for p in recent:
		if DirAccess.dir_exists_absolute(p):
			var b = Look.button("%s     %s" % [p.get_file(), p.get_base_dir()], func(): open_main(p))
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.clip_text = true
			list.add_child(b)
	if list.get_child_count() == 0:
		list.add_child(Look.label("Projects you open will be listed here.", Look.MUTED))
	note = Look.label("" if Git.git_path != "" else "Git was not found. Install it from git-scm.com, then restart Rootstock.", Look.BAD, 14, true)
	var scroll = ScrollContainer.new()
	scroll.custom_minimum_size.y = 260
	list.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(list)
	var box = Look.column([Look.label("Rootstock", Look.INK, 34),
		Look.label("Look after the Git repositories on this computer.", Look.MUTED, 16),
		Look.row([Look.button("Open Folder…", func(): pick(func(d): open_main(d)), true),
			Look.button("Create Repository…", func(): pick(func(d): open_main(d, true)))]),
		note, Look.row([look_button(), zoom_control()]), Look.label("Recent", Look.MUTED, 13), scroll], 14)
	box.custom_minimum_size.x = 620
	var center = CenterContainer.new()
	center.set_anchors_preset(PRESET_FULL_RECT)
	center.add_child(box)
	page.add_child(center)
	if menus: menus.update()
	get_window().title = "Rootstock"


func pick(done: Callable, title := "Choose a folder") -> void:
	var d = FileDialog.new()
	d.use_native_dialog = true
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	d.title = title
	add_child(d)
	d.dir_selected.connect(func(p):
		d.queue_free()
		done.call(p))
	d.canceled.connect(d.queue_free)
	d.popup_centered(Vector2i(800, 560))


func open_main(dir: String, create := false) -> void:
	if busy:
		return
	var repo = Repo.new()
	var r = repo.create(dir) if create else repo.open(dir)
	if not r.ok:
		note.text = r.err
		return
	if sessions.has(repo.path):
		sessions[repo.path].get_window().grab_focus()
		return
	for k in sessions.keys():
		if sessions[k].get_window() == get_window():
			sessions.erase(k)
	recent.erase(repo.path)
	recent.push_front(repo.path)
	recent = recent.slice(0, 12)
	_store()
	Look.clear(page)
	menus.fill_recent()
	var s = Session.new(self, repo)
	s.set_anchors_preset(PRESET_FULL_RECT)
	sessions[repo.path] = s
	page.add_child(s)


## Opens a worktree or submodule in its own window, or brings that window forward.
func open_window(dir: String, tab := "") -> Control:
	var repo = Repo.new()
	if not repo.open(dir).ok:
		return null
	if sessions.has(repo.path):
		var there = sessions[repo.path]
		there.get_window().grab_focus()
		if tab != "":
			there.show_tab(tab)
		return there
	var w = Window.new()
	_size_window(w, Vector2(1240, 800))
	w.theme = theme
	var back = ColorRect.new()
	back.color = Look.BG
	back.set_anchors_preset(PRESET_FULL_RECT)
	w.add_child(back)
	var s = Session.new(self, repo)
	s.set_anchors_preset(PRESET_FULL_RECT)
	w.add_child(s)
	sessions[repo.path] = s
	w.close_requested.connect(func():
		if busy:
			s.say("Wait for the current action to finish.")
			return
		sessions.erase(repo.path)
		w.queue_free())
	w.focus_entered.connect(func():
		menus.update()
		if not busy:
			s.refresh())
	add_child(w)
	w.position = get_window().position + Vector2i(60, 60) * sessions.size()
	w.show()
	if tab != "":
		s.show_tab(tab)
	return s


## Closes the window for a folder that is about to be removed.
func close_window(dir: String) -> bool:
	if not sessions.has(dir):
		return true
	var w = sessions[dir].get_window()
	if w == get_window():
		return false
	sessions.erase(dir)
	w.queue_free()
	return true


func refresh_all() -> void:
	for s in sessions.values():
		s.refresh()
