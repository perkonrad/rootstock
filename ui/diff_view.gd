extends ScrollContainer
## Shows a parsed diff, one block per hunk, with an optional button on each.

signal hunk_action(index: int)

const Look := preload("res://ui/look.gd")
const MAX_LINES := 3000

var list := VBoxContainer.new()
var font := Look.mono()


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 10)
	add_child(list)


func message(text: String) -> void:
	Look.clear(list)
	list.add_child(Look.label(text, Look.MUTED, 14, true))


func show_diff(diff: Dictionary, action := "") -> void:
	Look.clear(list)
	scroll_vertical = 0
	if diff.note != "":
		list.add_child(Look.label(diff.note, Look.MUTED, 14, true))
	var used := 0
	for i in diff.hunks.size():
		var h: Dictionary = diff.hunks[i]
		var head := Look.label(h.head, Look.MUTED, 12)
		head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.clip_text = true
		var top := Look.row([head])
		if action != "" and diff.exact:
			top.add_child(Look.button(action, func(): hunk_action.emit(i)))
		var body := RichTextLabel.new()
		body.fit_content = true
		body.scroll_active = false
		body.selection_enabled = true
		body.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		body.add_theme_font_override("normal_font", font)
		body.add_theme_font_size_override("normal_font_size", 13)
		for line in h.body.trim_suffix("\n").split("\n"):
			used += 1
			if used > MAX_LINES:
				break
			var color: Color = {"+": Look.GOOD, "-": Look.BAD, "\\": Look.MUTED}.get(line.left(1), Look.INK)
			body.push_color(color)
			body.add_text(line.trim_suffix("\r") + "\n")
			body.pop()
		list.add_child(Look.panel(Look.column([top, body], 6)))
		if used > MAX_LINES:
			list.add_child(Look.label("Only the first %d lines are shown." % MAX_LINES, Look.ACCENT))
			break
