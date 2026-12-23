extends Control
## Draws the repository, its worktrees and the shared submodule copies, with lines between them.

signal chosen(path: String)
signal opened(path: String)
signal context(path: String)
signal dropped(from_path: String, to_path: String)

const Look := preload("res://ui/look.gd")
const Card := preload("res://ui/tree_card.gd")
const REPO := Rect2(4, 16, 132, 70)
const TREES_X := 186.0
const STORE_X := 536.0
const STORE := Vector2(176, 72)

var data := {}
var cards := []
var top: Control
var stores := []   # [store, Rect2]
var selected := ""
var drag := []   # [from card, point] while dragging


func show_map(overview: Dictionary, pick: String) -> void:
	data = overview
	selected = pick
	Look.clear(self)
	cards.clear()
	stores.clear()
	var y := 16.0
	for i in data.trees.size():
		var t: Dictionary = data.trees[i]
		var c := Card.new(t, Look.lane(i), t.path == selected)
		c.position = Vector2(TREES_X, y)
		c.chosen.connect(func(): chosen.emit(t.path))
		c.opened.connect(func(): opened.emit(t.path))
		c.context.connect(func(): context.emit(t.path))
		c.dragged.connect(func(p): _drag(c, p))
		c.released.connect(func(p): _release(c, p))
		add_child(c)
		cards.append(c)
		y += c.size.y + 18
	top = Control.new()
	top.mouse_filter = MOUSE_FILTER_IGNORE
	top.draw.connect(_draw_drag)
	add_child(top)
	var sy := 16.0
	for s in data.stores:
		stores.append([s, Rect2(Vector2(STORE_X, sy), STORE)])
		sy += STORE.y + 18
	custom_minimum_size = Vector2(STORE_X + STORE.x + 4 if not stores.is_empty() else STORE_X - 60, maxf(maxf(y, sy), 130))
	queue_redraw()


## Drawn on a layer above the cards.
func _draw_drag() -> void:
	if drag.is_empty() or not is_instance_valid(drag[0]):
		return
	var start: Vector2 = drag[0].position + Vector2(18, 24)
	top.draw_line(start, drag[1], Look.TINT, 3, true)
	top.draw_circle(start, 5, Look.TINT, true, -1, true)
	top.draw_circle(drag[1], 6, Look.TINT, true, -1, true)


func _under(p: Vector2, from) -> Control:
	for c in cards:
		if c != from and not c.tree.missing and Rect2(c.position, c.size).has_point(p):
			return c
	return null


func _drag(from, p: Vector2) -> void:
	drag = [from, p]
	var target = _under(p, from)
	for c in cards:
		c.over = c == target
		c.queue_redraw()
	top.queue_redraw()


func _release(from, p: Vector2) -> void:
	drag = []
	for c in cards:
		c.over = false
		c.queue_redraw()
	top.queue_redraw()
	var target = _under(p, from)
	if target:
		dropped.emit(from.tree.path, target.tree.path)


func _curve(a: Vector2, b: Vector2, color: Color, dashed: bool) -> void:
	var pts := PackedVector2Array()
	var bend := Vector2((b.x - a.x) * 0.5, 0)
	for k in 25:
		pts.append(a.bezier_interpolate(a + bend, b - bend, b, k / 24.0))
	if not dashed:
		draw_polyline(pts, color, 2, true)
		return
	for k in range(0, 24, 2):
		draw_line(pts[k], pts[k + 1], color, 2, true)


func _draw() -> void:
	if data.is_empty() or cards.is_empty():
		return
	var font := get_theme_default_font()
	for c in cards:
		_curve(Vector2(REPO.end.x, REPO.get_center().y), c.position + Vector2(0, 24), Look.MUTED if c.tree.missing else c.color, c.tree.missing)
	for c in cards:
		for n in c.tree.subs.size():
			var s: Dictionary = c.tree.subs[n]
			for st in stores:
				if st[0].name == s.name and s.state != "absent":
					var shared: bool = s.state != "separate"
					_curve(c.position + Vector2(c.size.x, 92 + 20 * n), Vector2(STORE_X, st[1].get_center().y),
						c.color if shared else Look.SIDE_B, not shared)
	draw_style_box(Look.box(Look.PANEL, 0, 6, Look.LINE), REPO)
	draw_string(font, REPO.position + Vector2(12, 30), "One repository", HORIZONTAL_ALIGNMENT_LEFT, 116, 14, Look.INK)
	draw_string(font, REPO.position + Vector2(12, 52), "%d %s" % [cards.size(), "worktree" if cards.size() == 1 else "worktrees"],
		HORIZONTAL_ALIGNMENT_LEFT, 116, 13, Look.MUTED)
	for st in stores:
		var s: Dictionary = st[0]
		draw_style_box(Look.box(Look.PANEL, 0, 6, Look.GOOD if s.exists else Look.LINE), st[1])
		draw_string(font, st[1].position + Vector2(12, 26), Look.fit(font, s.name, 154, 14), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Look.INK)
		var line: String = "not downloaded yet" if not s.exists else "one copy, %d %s" % [s.shared, "checkout" if s.shared == 1 else "checkouts"]
		draw_string(font, st[1].position + Vector2(12, 46), line, HORIZONTAL_ALIGNMENT_LEFT, 156, 12, Look.MUTED)
		if s.separate > 0:
			draw_string(font, st[1].position + Vector2(12, 63), "+ %d separate" % s.separate, HORIZONTAL_ALIGNMENT_LEFT, 156, 12, Look.SIDE_B)
