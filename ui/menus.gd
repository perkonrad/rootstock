extends MenuBar
## The app's menus. On a Mac they appear in the system menu bar; elsewhere inside the window.

const Look := preload("res://ui/look.gd")
const CMD := KEY_MASK_CMD_OR_CTRL
const TABS := ["Changes", "History", "Worktrees", "Conflicts", "Upkeep", "Recovery"]

var hub
var checks := []   # [menu, item index, callable that says whether it is available]
var recent := PopupMenu.new()
var appearance := PopupMenu.new()
var scheme := PopupMenu.new()
const Schemes := preload("res://ui/schemes.gd")


func _init(owner_hub) -> void:
	hub = owner_hub
	prefer_global_menu = hub.native_menus


func _ready() -> void:
	var project = func(): return hub.active() != null
	var ready_ = func(): return project.call() and not hub.active().state.is_empty()
	var idle = func(): return ready_.call() and hub.active().state.operation == ""
	var file = _menu("File", [
		["New Repository…", CMD | KEY_N, func(): hub.pick(func(d): hub.open_main(d, true))],
		["Open…", CMD | KEY_O, func(): hub.pick(func(d): hub.open_main(d))],
		["Open Recent", recent],
		[],
		["New Worktree…", CMD | KEY_MASK_SHIFT | KEY_N, func():
			hub.active().show_tab("Worktrees")
			hub.active().tabs.get_current_tab_control().new_tree(""), idle],
		["Save Backup…", 0, func():
			hub.active().show_tab("Upkeep")
			hub.active().tabs.get_current_tab_control()._backup(), ready_],
		["Show in Finder" if OS.get_name() == "macOS" else "Show Folder", CMD | KEY_MASK_SHIFT | KEY_R, func(): OS.shell_show_in_file_manager(hub.active().repo.path), project],
		[],
		["Close", CMD | KEY_W, func(): hub.close_active()]])
	recent.id_pressed.connect(func(i):
		if i == 999:
			hub.recent = []
			hub._store()
			fill_recent()
		else:
			hub.open_main(hub.recent[i]))
	_menu("Edit", [
		["Undo", CMD | KEY_Z, _text.bind(5)], ["Redo", CMD | KEY_MASK_SHIFT | KEY_Z, _text.bind(6)], [],
		["Cut", CMD | KEY_X, _text.bind(0)], ["Copy", CMD | KEY_C, _text.bind(1)],
		["Paste", CMD | KEY_V, _text.bind(2)], ["Select All", CMD | KEY_A, _text.bind(4)]])
	var view = TABS.map(func(t): return [t, CMD | (KEY_1 + TABS.find(t)), func(): hub.active().show_tab(t), project])
	view.append_array([[],
		["Hide or Show Sidebar", CMD | (KEY_MASK_CTRL if OS.get_name() == "macOS" else KEY_MASK_ALT) | KEY_S, func(): hub.active().toggle_side(), project],
		["Refresh", CMD | KEY_R, func(): hub.active().refresh(), project], [],
		["Appearance", appearance],
		["Color Scheme", scheme], [],
		["Zoom In", CMD | KEY_EQUAL, func(): hub.change_zoom(1)],
		["Zoom Out", CMD | KEY_MINUS, func(): hub.change_zoom(-1)],
		["Actual Size", CMD | KEY_0, func(): hub.change_zoom(0)], [],
		["Enter or Exit Full Screen", KEY_F11 if OS.get_name() != "macOS" else CMD | KEY_MASK_CTRL | KEY_F, func():
			var w = hub.focused_window()
			w.mode = Window.MODE_WINDOWED if w.mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN]])
	_menu("View", view)
	for n in ["System", "Light", "Dark"]:
		appearance.add_radio_check_item(n)
	for n in Schemes.names():
		scheme.add_radio_check_item(n)
	appearance.index_pressed.connect(func(i): hub.set_look(appearance.get_item_text(i), hub.scheme))
	scheme.index_pressed.connect(func(i): hub.set_look(hub.appearance, scheme.get_item_text(i)))
	_menu("Repository", [
		["Commit", CMD | KEY_ENTER, func():
			hub.active().show_tab("Changes")
			hub.active().tabs.get_current_tab_control()._commit(), ready_],
		["Undo Last Commit", 0, func(): hub.active()._undo(), func(): return idle.call() and hub.active().state.commits.size() > 1], [],
		["Fetch", CMD | KEY_MASK_SHIFT | KEY_F, func(): hub.active().fetch(), func(): return ready_.call() and not hub.active().state.remotes.is_empty()],
		["Push", CMD | KEY_MASK_SHIFT | KEY_U, func(): hub.active().push(), func(): return ready_.call() and hub.active().can_push()], [],
		["New Branch…", CMD | KEY_MASK_SHIFT | KEY_B, func(): hub.active().new_branch("HEAD"), ready_],
		["New Tag…", CMD | KEY_MASK_SHIFT | KEY_T, func(): hub.active().new_tag("HEAD"), ready_], [],
		["Stash Changes…", CMD | KEY_MASK_SHIFT | KEY_S, func(): hub.active()._stash(), idle],
		["Pop Stash", CMD | KEY_MASK_SHIFT | KEY_P, func(): hub.active().stash_do("pop", hub.active().state.stashes[0]),
			func(): return idle.call() and not hub.active().state.stashes.is_empty()], [],
		["Continue", 0, func(): hub.active().go_on.pressed.emit(), func(): return ready_.call() and hub.active().state.operation != "" and not hub.active().go_on.disabled],
		["Abort…", 0, func(): hub.active().abort(), func(): return ready_.call() and hub.active().state.operation != ""]])
	var win = _menu("Window", [
		["Minimize", CMD | KEY_M, func(): hub.focused_window().mode = Window.MODE_MINIMIZED],
		["Zoom", 0, func():
			var w = hub.focused_window()
			w.mode = Window.MODE_WINDOWED if w.mode == Window.MODE_MAXIMIZED else Window.MODE_MAXIMIZED]])
	var help = _menu("Help", [["Rootstock Help", 0, func(): hub.show_help()]])
	if NativeMenu.has_system_menu(NativeMenu.WINDOW_MENU_ID):
		win.system_menu_id = NativeMenu.WINDOW_MENU_ID
		help.system_menu_id = NativeMenu.HELP_MENU_ID
	file.about_to_popup.connect(update)
	fill_recent()
	update()


func _menu(title: String, items: Array) -> PopupMenu:
	var m = PopupMenu.new()
	m.name = title
	var acts = []
	for it in items:
		if it.is_empty():
			m.add_separator()
			acts.append(null)
		elif it[1] is PopupMenu:
			m.add_submenu_node_item(it[0], it[1])
			acts.append(null)
		else:
			m.add_item(it[0], acts.size(), it[1])
			acts.append(it[2])
			if it.size() > 3:
				checks.append([m, acts.size() - 1, it[3]])
	m.id_pressed.connect(func(i):
		if acts[i] != null:
			acts[i].call())
	add_child(m)
	return m


func update() -> void:
	for i in appearance.item_count:
		appearance.set_item_checked(i, appearance.get_item_text(i) == hub.appearance)
	for i in scheme.item_count:
		scheme.set_item_checked(i, scheme.get_item_text(i) == hub.scheme)
	for c in checks:
		c[0].set_item_disabled(c[1], not c[2].call())


func fill_recent() -> void:
	recent.clear()
	for i in hub.recent.size():
		recent.add_item(hub.recent[i].get_file(), i)
	if recent.item_count > 0:
		recent.add_separator()
	recent.add_item("Clear Menu", 999)
	recent.set_item_disabled(recent.item_count - 1, hub.recent.is_empty())


## Edit commands go to whichever text has the keyboard.
func _text(action: int) -> void:
	var c = hub.focused_window().gui_get_focus_owner()
	if c is TextEdit or c is LineEdit:
		c.menu_option(action)
	elif c is RichTextLabel and action in [1, 4]:
		c.menu_option(RichTextLabel.MENU_COPY if action == 1 else RichTextLabel.MENU_SELECT_ALL)
