extends VBoxContainer

const Look := preload("res://ui/look.gd")

var app
var list := Tree.new()
var branch_button: Button
var apply_button: Button
var lost := []
var searched := false


func _init(main) -> void:
	app = main
	name = "Recovery"
	add_theme_constant_override("separation", 10)
	branch_button = Look.button("Restore as Branch…", func(): app.new_branch(_it().oid), true)
	apply_button = Look.button("Apply These Changes", func():
		var oid = _it().oid
		app.act("Applying", func(): return app.repo.apply_snapshot(oid), "Applied to your files."))
	var pad = MarginContainer.new()
	pad.add_theme_constant_override("margin_top", 8)
	pad.add_child(Look.row([Look.label("Nothing here changes your files until you restore it.", Look.MUTED, 14, true),
		Look.button("Search for Lost Commits", _search), apply_button, branch_button]))
	add_child(pad)
	list.columns = 3
	list.hide_root = true
	list.set_column_expand(0, false)
	list.set_column_custom_minimum_width(0, 210)
	list.set_column_expand(2, false)
	list.set_column_custom_minimum_width(2, 110)
	list.select_mode = Tree.SELECT_ROW
	list.item_selected.connect(_buttons)
	add_child(Look.grow(list))


func _it() -> Dictionary:
	var i = list.get_selected()
	return i.get_metadata(0) if i and i.get_metadata(0) is Dictionary else {}


func _buttons() -> void:
	branch_button.disabled = _it().is_empty()
	apply_button.disabled = not _it().get("changes", false)


func refresh(_s: Dictionary) -> void:
	if is_visible_in_tree():
		shown()


func shown() -> void:
	var r = await app.job("", func(): return [app.repo.snapshots(), app.repo.reflog()])
	if r == null:
		return
	list.clear()
	var root_item = list.create_item()
	var group = func(text, items, empty):
		var g = list.create_item(root_item)
		g.set_text(0, text)
		g.set_custom_color(0, Look.ACCENT)
		for c in 3:
			g.set_selectable(c, false)
		if items.is_empty():
			g.set_text(1, empty)
			g.set_custom_color(1, Look.MUTED)
		for x in items:
			var i = list.create_item(g)
			i.set_text(0, x.when)
			i.set_custom_color(0, Look.MUTED)
			i.set_text(1, x.text if not x.has("label") else "%s:  %s" % [x.label, x.text])
			i.set_text(2, x.oid.left(8))
			i.set_custom_color(2, Look.MUTED)
			i.set_metadata(0, x)
	group.call("Safety snapshots", r[0], "None yet. One is saved before anything is discarded.")
	if searched:
		group.call("Lost commits", lost, "None found.")
	group.call("Where HEAD has been", r[1], "No history yet.")
	_buttons()


func _search() -> void:
	app.say("Searching…")
	lost = await app.job("", func(): return app.repo.lost_commits())
	searched = true
	app.say("Found %d." % lost.size())
	shown()
