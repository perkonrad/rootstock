extends HSplitContainer
## Three-way conflict editor: A, the common ancestor and B side by side, with the result below.

const Look := preload("res://ui/look.gd")

var app
var files := ItemList.new()
var heading := Look.label("", Look.INK, 16)
var counter := Look.label("", Look.MUTED, 14)
var list := VBoxContainer.new()
var scroll := ScrollContainer.new()
var save: Button
var nav: HBoxContainer
var file := ""
var model
var cards := []
var at := 0


func _init(main) -> void:
	app = main
	name = "Conflicts"
	files.custom_minimum_size.x = 210
	files.item_selected.connect(func(i): _open(files.get_item_metadata(i)))
	add_child(files)
	save = Look.button("Save File", _save, true)
	nav = Look.row([counter, Look.button("Previous", func(): _go(-1)), Look.button("Next", func(): _go(1)),
		Look.button("All A", func(): _all("a")), Look.button("All B", func(): _all("b")), save])
	heading.size_flags_horizontal = SIZE_EXPAND_FILL
	heading.clip_text = true
	list.size_flags_horizontal = SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 10)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.add_child(list)
	add_child(Look.grow(Look.column([Look.row([heading, nav]), Look.grow(scroll)])))


func refresh(s: Dictionary) -> void:
	files.clear()
	var paths = s.status.conflicts.map(func(c): return c.path)
	for p in paths:
		var n = files.add_item(p)
		files.set_item_metadata(n, p)
	if file in paths:
		files.select(paths.find(file))   # keep the choices already made
		return
	file = ""
	model = null
	if paths.is_empty():
		Look.clear(list)
		nav.hide()
		heading.text = "No conflicts" if s.operation == "" else "All conflicts are resolved"
		list.add_child(Look.label("When a merge, rebase or stash overlaps with your work, the files appear here." if s.operation == ""
			else "Choose Continue at the top to finish the %s." % s.operation, Look.MUTED, 14, true))
	else:
		files.select(0)
		_open(paths[0])


func _names() -> Array:
	if app.state.operation == "rebase":
		return ["A: already on the new base", "B: your commit being replayed"]
	return ["A: %s, what you have" % app.state.status.head, "B: incoming"]


func _open(path: String) -> void:
	file = path
	model = null
	var c = await app.job("", func(): return app.repo.load_conflict(path))
	if file != path or c == null:
		return
	Look.clear(list)
	cards.clear()
	heading.text = path
	if not c.ok:
		list.add_child(Look.label(c.err, Look.BAD, 14, true))
		return
	nav.visible = c.mode == "text"
	var n = _names()
	if c.mode == "sides":
		list.add_child(Look.label(c.note, Look.INK, 14, true))
		var choose = func(side, exists): app.act("Resolving", func(): return app.repo.take_side(path, side, exists), "Resolved.")
		list.add_child(Look.row([
			Look.button("Keep A" if c.has_a else "Delete it (A)", func(): choose.call("a", c.has_a)),
			Look.button("Keep B" if c.has_b else "Delete it (B)", func(): choose.call("b", c.has_b))]))
		list.add_child(Look.label("%s\n%s" % n, Look.MUTED, 13, true))
		return
	model = c.model
	for i in model.chunks.size():
		var k = model.chunks[i]
		if k.kind == "same":
			var lines = k.text.trim_suffix("\n").split("\n")
			var text = k.text.trim_suffix("\n") if lines.size() <= 7 else "%s\n   … %d matching lines …\n%s" % [
				"\n".join(lines.slice(0, 3)), lines.size() - 6, "\n".join(lines.slice(-3))]
			list.add_child(_code(text, Look.MUTED))
		else:
			cards.append(_card(i, k, n))
	at = 0
	_count()


func _code(text: String, color: Color) -> RichTextLabel:
	var r = RichTextLabel.new()
	r.fit_content = true
	r.selection_enabled = true
	r.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	r.size_flags_horizontal = SIZE_EXPAND_FILL
	r.add_theme_font_override("normal_font", Look.mono())
	r.add_theme_font_size_override("normal_font_size", 13)
	r.add_theme_color_override("default_color", color)
	r.add_text(text if text != "" else "(nothing)")
	return r


func _card(i: int, k: Dictionary, names: Array) -> Dictionary:
	var result = TextEdit.new()
	result.add_theme_font_override("font", Look.mono())
	result.add_theme_font_size_override("font_size", 13)
	result.scroll_fit_content_height = true
	result.placeholder_text = "Choose a side, or type the result here"
	var card = {"index": i, "result": result}
	var pane = func(text, body, color):
		var p = Look.panel(Look.column([Look.label(text, color, 12, true), _code(body.trim_suffix("\n"), Look.INK)], 6), Look.BG, 8)
		p.size_flags_horizontal = SIZE_EXPAND_FILL
		return p
	var use = func(text, choice): return Look.button(text, func():
		model.choose(i, choice)
		_sync(card))
	var node = Look.panel(Look.column([
		Look.row([pane.call(names[0], k.a, Look.SIDE_A), pane.call("Before either change", k.base, Look.MUTED), pane.call(names[1], k.b, Look.SIDE_B)]),
		Look.row([use.call("Use A", "a"), use.call("Use B", "b"), use.call("A then B", "ab"), use.call("B then A", "ba"),
			Look.button("Leave Empty", func():
				model.set_custom(i, "")
				_sync(card))]),
		Look.label("Result", Look.GOOD, 12), result]))
	card["node"] = node
	result.text_changed.connect(func():
		var t = result.text
		# Keep the line ending that the sections have, so the next line isn't glued on.
		if t != "" and not t.ends_with("\n") and (k.a + k.b).ends_with("\n"):
			t += "\r\n" if (k.a + k.b).ends_with("\r\n") else "\n"
		model.set_custom(i, t)
		_count())
	list.add_child(node)
	return card


func _sync(card: Dictionary) -> void:
	var r = model.chunks[card.index].result
	card.result.text = r.trim_suffix("\n").trim_suffix("\r")
	card.result.placeholder_text = "(nothing)"
	_count()


func _all(side: String) -> void:
	for c in cards:
		model.choose(c.index, side)
		_sync(c)


func _go(step: int) -> void:
	if cards.is_empty():
		return
	at = wrapi(at + step, 0, cards.size())
	scroll.scroll_vertical = int(cards[at].node.position.y) - 20
	_count()


func _count() -> void:
	var left = model.remaining()
	counter.text = "Conflict %d of %d, %s" % [at + 1, cards.size(), "all chosen" if left == 0 else "%d left" % left]
	save.disabled = left > 0
	for c in cards:
		var done = model.chunks[c.index].done
		c.node.add_theme_stylebox_override("panel", Look.box(Look.PANEL, 10, 5, Look.GOOD if done else Look.ACCENT))


func _save() -> void:
	var path = file
	var text = model.build()
	app.act("Saving", func(): return app.repo.save_resolution(path, text), "%s is resolved." % path)
