extends Control
## Draws the commit list. Only visible rows are drawn, so long histories stay quick.

signal picked(index: int)          # -1 is the uncommitted-changes row
signal menu(index: int, at: Vector2)
signal opened(index: int)

const Look := preload("res://ui/look.gd")
const ROW := 30.0
const LANE := 16.0
const MAX_LANES := 14

var commits := []
var rows := []
var dirty := 0
var selected := -2
var bar := VScrollBar.new()


func _init() -> void:
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	add_child(bar)
	bar.value_changed.connect(func(_v): queue_redraw())
	resized.connect(_fit)


func show_commits(list: Array, layout: Array, changed: int) -> void:
	var keep: String = commits[selected].oid if selected >= 0 and selected < commits.size() else ""
	commits = list
	rows = layout
	dirty = changed
	if keep != "":
		selected = -2
		for i in commits.size():
			if commits[i].oid == keep:
				selected = i
				break
	elif selected == -1 and dirty == 0:
		selected = -2
	_fit()


func reveal(oid: String) -> void:
	for i in commits.size():
		if commits[i].oid == oid:
			_select(i)
			return


func _offset() -> int:
	return 1 if dirty > 0 else 0


func _fit() -> void:
	bar.position = Vector2(size.x - 12, 0)
	bar.size = Vector2(12, size.y)
	bar.max_value = (commits.size() + _offset()) * ROW
	bar.page = size.y
	bar.visible = bar.max_value > size.y
	queue_redraw()


func _select(i: int) -> void:
	if i < -_offset() or i >= commits.size():
		return
	selected = i
	var y := (i + _offset()) * ROW
	if y < bar.value:
		bar.value = y
	elif y + ROW > bar.value + size.y:
		bar.value = y + ROW - size.y
	queue_redraw()
	picked.emit(i)


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed:
		var i := int((e.position.y + bar.value) / ROW) - _offset()
		match e.button_index:
			MOUSE_BUTTON_WHEEL_UP: bar.value -= ROW * 2 * maxf(e.factor, 0.2)
			MOUSE_BUTTON_WHEEL_DOWN: bar.value += ROW * 2 * maxf(e.factor, 0.2)
			MOUSE_BUTTON_LEFT:
				grab_focus()
				_select(i)
				if e.double_click and i < commits.size():
					opened.emit(i)
			MOUSE_BUTTON_RIGHT:
				if i >= 0 and i < commits.size():
					_select(i)
					menu.emit(i, get_screen_transform() * e.position)
	elif e is InputEventPanGesture:
		bar.value += e.delta.y * ROW
	elif e.is_action_pressed("ui_down", true):
		_select(maxi(selected + 1, -_offset()))
		accept_event()
	elif e.is_action_pressed("ui_up", true):
		_select(selected - 1)
		accept_event()
	elif e.is_action_pressed("ui_menu") and selected >= 0:
		menu.emit(selected, get_screen_transform() * Vector2(200, (selected + 1 + _offset()) * ROW - bar.value))


func _x(lane: int) -> float:
	return 18 + mini(lane, MAX_LANES) * LANE


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Look.BG)
	var font := get_theme_default_font()
	var first := int(bar.value / ROW)
	var last := mini(first + int(size.y / ROW) + 2, commits.size() + _offset())
	var right := size.x - 24
	var narrow := size.x < 640
	for n in range(first, last):
		var i := n - _offset()
		var y := n * ROW - bar.value
		var mid := y + ROW / 2
		var base := mid + 5
		if i == selected:
			draw_rect(Rect2(0, y, size.x, ROW), Look.RAISED)
			draw_rect(Rect2(0, y, 3, ROW), Look.TINT)
		if i == -1:
			draw_arc(Vector2(_x(0), mid), 5, 0, TAU, 20, Look.ACCENT, 2, true)
			draw_string(font, Vector2(_x(1) + 8, base), "Uncommitted changes: %d %s" % [dirty, "file" if dirty == 1 else "files"],
				HORIZONTAL_ALIGNMENT_LEFT, right - 60, 14, Look.ACCENT)
			continue
		var c: Dictionary = commits[i]
		var r: Dictionary = rows[i]
		var widest: int = r.col
		for s in r.top:
			widest = maxi(widest, maxi(s[0], s[1]))
			_line(Vector2(_x(s[0]), y), Vector2(_x(s[1]), mid), Look.lane(s[2]), true)
		for s in r.bottom:
			widest = maxi(widest, maxi(s[0], s[1]))
			_line(Vector2(_x(s[0]), mid), Vector2(_x(s[1]), y + ROW), Look.lane(s[2]), false)
		var dot := Vector2(_x(r.col), mid)
		draw_circle(dot, 5.5, Look.lane(r.color), true, -1, true)
		if c.parents.size() > 1:
			draw_circle(dot, 2.5, Look.BG, true, -1, true)
		var x := _x(widest) + 16
		for ref in c.refs:
			var color: Color = {"heads": Look.GOOD, "tags": Look.ACCENT, "head": Look.BAD}.get(ref.kind, Look.MUTED)
			var text: String = ref.name if ref.name.length() < 30 else ref.name.left(28) + "…"
			var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 14
			if x + w > right * 0.6:
				break
			var chip := Rect2(x, y + 6, w, ROW - 12)
			draw_style_box(Look.box(color if ref.current else Color(color, 0.16), 0, 4), chip)
			draw_string(font, Vector2(x + 7, mid + 4), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12,
				Look.BG if ref.current else color)
			x += w + 6
		var meta := 0.0 if narrow else 300.0
		draw_string(font, Vector2(x + 2, base), Look.fit(font, c.subject, maxf(right - meta - x - 16, 20), 14), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Look.INK)
		if not narrow:
			draw_string(font, Vector2(right - 290, base), Look.fit(font, c.author, 130, 13), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Look.MUTED)
			draw_string(font, Vector2(right - 145, base), c.when, HORIZONTAL_ALIGNMENT_LEFT, 145, 13, Look.MUTED)
	if has_focus():
		draw_rect(Rect2(Vector2(1, 1), size - Vector2(2, 2)), Color(Look.TINT, 0.6), false, 1)


func _line(a: Vector2, b: Vector2, color: Color, upper: bool) -> void:
	if is_equal_approx(a.x, b.x):
		draw_line(a, b, color, 2, true)
		return
	var h := (b.y - a.y) * 0.6
	var pts := PackedVector2Array()
	var c1 := a + Vector2(0, h) if upper else a + Vector2((b.x - a.x) * 0.6, 0)
	var c2 := b - Vector2((b.x - a.x) * 0.6, 0) if upper else b - Vector2(0, h)
	for k in 11:
		pts.append(a.bezier_interpolate(c1, c2, b, k / 10.0))
	draw_polyline(pts, color, 2, true)
