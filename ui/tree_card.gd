extends Control
## One worktree on the map. Click to select, double-click to open, drag onto another to combine.

signal chosen
signal opened
signal dragged(at: Vector2)     # in map coordinates
signal released(at: Vector2)
signal context

const Look := preload("res://ui/look.gd")

var tree := {}
var selected := false
var color := Look.GOOD
var over := false
var press := Vector2.INF
var dragging := false


func _init(t: Dictionary, c: Color, s: bool) -> void:
	tree = t
	color = c
	selected = s
	focus_mode = FOCUS_ALL
	custom_minimum_size = Vector2(294, 92 + 20 * t.subs.size())
	size = custom_minimum_size
	tooltip_text = t.path


func _gui_input(e: InputEvent) -> void:
	# Choosing rebuilds the map, so it waits until the button is released.
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed and e.double_click:
			press = Vector2.INF
			opened.emit()
		elif e.pressed:
			press = e.position
		elif dragging:
			dragging = false
			press = Vector2.INF
			released.emit(position + e.position)
		elif press != Vector2.INF:
			press = Vector2.INF
			chosen.emit()
	elif e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_RIGHT:
		context.emit()
	elif e is InputEventMouseMotion and press != Vector2.INF and not tree.missing:
		if dragging or e.position.distance_to(press) > 6:
			dragging = true
			dragged.emit(position + e.position)
	elif e.is_action_pressed("ui_accept"):
		(opened if selected else chosen).emit()


func label() -> String:
	return tree.branch if tree.branch != "" else "detached at " + tree.oid.left(8)


func _draw() -> void:
	var font := get_theme_default_font()
	var edge := Look.TINT if selected or over or has_focus() else Look.LINE
	draw_style_box(Look.box(Look.RAISED if selected or over else Look.PANEL, 0, 6, edge), Rect2(Vector2.ZERO, size))
	draw_circle(Vector2(18, 24), 6, Look.MUTED if tree.missing else color, true, -1, true)
	var w := size.x - 44
	draw_string(font, Vector2(34, 30), Look.fit(font, label(), w - (76 if tree.current or tree.primary else 0), 16), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Look.INK)
	var tag: String = "this window" if tree.current else ("main" if tree.primary else "")
	draw_string(font, Vector2(size.x - 100, 29), tag, HORIZONTAL_ALIGNMENT_RIGHT, 88, 12, Look.ACCENT if tree.current else Look.MUTED)
	draw_string(font, Vector2(34, 52), Look.fit(font, tree.path.get_file(), w, 13), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Look.MUTED)
	var bits := []
	if tree.missing:
		bits.append("folder is missing")
	else:
		bits.append("clean" if tree.changes == 0 else "%d changed" % tree.changes)
		if tree.get("ahead", 0) > 0: bits.append("%d ahead" % tree.ahead)
		if tree.get("behind", 0) > 0: bits.append("%d behind" % tree.behind)
		if tree.locked: bits.append("locked")
	draw_string(font, Vector2(34, 74), "   ".join(bits), HORIZONTAL_ALIGNMENT_LEFT, w, 13,
		Look.BAD if tree.missing else (Look.ACCENT if tree.changes > 0 else Look.GOOD))
	var y := 96.0
	for s in tree.subs:
		draw_string(font, Vector2(34, y), Look.fit(font, s.path, 130, 12), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Look.INK)
		var word: String = {"first": "shared copy", "shared": "shared", "separate": "separate clone", "absent": "not set up"}[s.state]
		if s.state != "absent" and s.head != s.recorded:
			word += ", moved"
		draw_string(font, Vector2(size.x - 152, y), word, HORIZONTAL_ALIGNMENT_RIGHT, 140, 12,
			{"first": Look.GOOD, "shared": Look.GOOD, "separate": Look.SIDE_B, "absent": Look.MUTED}[s.state])
		y += 20
