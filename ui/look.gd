extends RefCounted
## Colours, theme and small widget helpers.

const Schemes := preload("res://ui/schemes.gd")

static var BG: Color
static var PANEL: Color
static var RAISED: Color
static var SELECT: Color
static var LINE: Color
static var INK: Color
static var MUTED: Color
static var ACCENT: Color    # "needs attention"
static var TINT: Color      # selection and main buttons; follows the system accent colour
static var SIDE_A: Color
static var SIDE_B: Color
static var GOOD: Color
static var BAD: Color
static var LANES := []


## Follows the system's light or dark appearance.
static func use_appearance(dark: bool, scheme_name := "Default") -> void:
	var c := (["19201d", "212a26", "2d3833", "3d4a44", "3b4842", "e6eae3", "a3b0a8", "e2b04a", "6fb1e0", "e58f65", "8fc97a", "f0867e"]
		if dark else ["f4f6f3", "ffffff", "e9edE8", "d6ddd6", "c5cdc6", "1b211e", "57625c", "8a5a00", "1c689f", "a8481a", "2c7328", "b8322a"])
	var v := c.map(func(h): return Color(h))
	BG = v[0]; PANEL = v[1]; RAISED = v[2]; SELECT = v[3]; LINE = v[4]; INK = v[5]; MUTED = v[6]
	ACCENT = v[7]; SIDE_A = v[8]; SIDE_B = v[9]; GOOD = v[10]; BAD = v[11]
	LANES = [GOOD, SIDE_A, SIDE_B] + (["c596d8", "e2b04a", "66c2b0", "e287a4", "b5bd68"] if dark
		else ["7d4699", "8a5a00", "17756a", "a93a63", "616b14"]).map(func(h): return Color(h))
	var system := DisplayServer.get_accent_color()
	TINT = system if system.a > 0 else ACCENT
	var scheme := Schemes.find(scheme_name)
	if scheme[1] == "":
		return
	var accent := Color(scheme[1])
	var amount := 0.07 if dark else 0.04
	BG = BG.lerp(accent, amount)
	PANEL = PANEL.lerp(accent, amount * (1.0 if dark else 0.4))
	RAISED = RAISED.lerp(accent, amount * 1.3)
	SELECT = SELECT.lerp(accent, amount * 3)
	LINE = LINE.lerp(accent, amount * 3)
	TINT = Schemes.readable(accent, BG, 3.0)
	ACCENT = Schemes.readable(Color(scheme[2]), RAISED, 4.5)
	INK = Schemes.readable(INK, SELECT, 7.0)
	MUTED = Schemes.readable(MUTED, RAISED, 4.5)
	GOOD = Schemes.readable(GOOD, SELECT, 4.5)
	BAD = Schemes.readable(BAD, SELECT, 4.5)
	LANES = Schemes.distinct(scheme[3], LANES, BG)
	SIDE_A = Schemes.readable(LANES[0], RAISED, 4.5)
	SIDE_B = Schemes.readable(LANES[1], RAISED, 4.5)


static func lane(i: int) -> Color:
	return LANES[i % LANES.size()]


static func box(color: Color, margin := 8, radius := 5, border := Color.TRANSPARENT) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(margin)
	if border.a > 0:
		s.border_color = border
		s.set_border_width_all(1)
	return s


static func mono() -> Font:
	if FileAccess.file_exists("/System/Library/Fonts/SFNSMono.ttf"):
		return _system_file("/System/Library/Fonts/SFNSMono.ttf")
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["SF Mono", "Menlo", "Cascadia Mono", "Consolas", "DejaVu Sans Mono", "monospace"])
	return f


static var fonts := {}


## Reads the system's own font from where macOS keeps it. Nothing is copied into the app.
static func _system_file(path: String) -> Font:
	if not fonts.has(path):
		var f := FontFile.new()
		if f.load_dynamic_font(path) != OK:
			return ThemeDB.fallback_font
		fonts[path] = f
	return fonts[path]


static func ui_font() -> Font:
	if FileAccess.file_exists("/System/Library/Fonts/SFNS.ttf"):
		var v := FontVariation.new()
		v.base_font = _system_file("/System/Library/Fonts/SFNS.ttf")
		# The cut meant for small text; the default one is spaced for headlines.
		v.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("opsz"): 17}
		return v
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Segoe UI", "Cantarell", "Noto Sans", "sans-serif"])
	return f


static func theme() -> Theme:
	var t := Theme.new()
	t.default_font = ui_font()
	t.default_font_size = 14
	for type in ["Button", "MenuButton", "OptionButton"]:
		var pad := func(c: Color, b := LINE):
			var s := box(c, 6, 5, b)
			s.content_margin_left = 12
			s.content_margin_right = 12
			return s
		t.set_stylebox("normal", type, pad.call(RAISED))
		t.set_stylebox("hover", type, pad.call(SELECT))
		t.set_stylebox("pressed", type, pad.call(LINE))
		t.set_stylebox("disabled", type, pad.call(PANEL))
		t.set_color("font_color", type, INK)
		t.set_color("font_disabled_color", type, Color(MUTED, 0.55))
		var focus := box(Color.TRANSPARENT, 6, 5, TINT)
		focus.draw_center = false
		t.set_stylebox("focus", type, focus)
	t.set_type_variation("Primary", "Button")
	for state in {"normal": TINT, "hover": TINT.lightened(0.12), "pressed": TINT.darkened(0.12)}:
		var s := box({"normal": TINT, "hover": TINT.lightened(0.12), "pressed": TINT.darkened(0.12)}[state], 6)
		s.content_margin_left = 14
		s.content_margin_right = 14
		t.set_stylebox(state, "Primary", s)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, "Primary", Schemes.ink_on(TINT))
	for type in ["Button", "MenuButton", "OptionButton", "CheckBox", "CheckButton"]:
		for c in ["font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
			t.set_color(c, type, INK)
	for type in ["CheckBox", "CheckButton"]:
		for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
			t.set_stylebox(state, type, box(Color.TRANSPARENT, 5))
		for c in ["checkbox_checked_color", "button_checked_color", "checkbox_unchecked_color", "button_unchecked_color"]:
			t.set_color(c, type, Color.WHITE)
	# Drawn here because Godot's own empty boxes are solid grey, which looks ticked in light mode.
	for faded in [false, true]:
		var end := "_disabled" if faded else ""
		var ring := Color(MUTED, 0.45) if faded else MUTED
		var fill := Color(TINT, 0.45) if faded else TINT
		var mark := Schemes.ink_on(TINT)
		var empty_box := _icon(16, _shape('rect x="1.5" y="1.5" width="13" height="13" rx="3"', BG, ring))
		var ticked := _icon(16, _shape('rect x="1.5" y="1.5" width="13" height="13" rx="3"', fill, fill)
			+ '<path d="M4.5 8.2 7 10.7 11.6 5.6" fill="none" stroke="#%s" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>' % mark.to_html(false))
		var empty_dot := _icon(16, _shape('circle cx="8" cy="8" r="6.2"', BG, ring))
		var dotted := _icon(16, _shape('circle cx="8" cy="8" r="6.2"', fill, fill) + _shape('circle cx="8" cy="8" r="2.4"', mark, mark))
		for type in ["CheckBox", "PopupMenu"]:
			t.set_icon("unchecked" + end, type, empty_box)
			t.set_icon("checked" + end, type, ticked)
			t.set_icon("radio_unchecked" + end, type, empty_dot)
			t.set_icon("radio_checked" + end, type, dotted)
		for way in ["", "_mirrored"]:
			var on_x: int = 11 if way else 25
			t.set_icon("unchecked" + end + way, "CheckButton", _icon(36, _shape('rect x="1" y="1" width="34" height="18" rx="9"', BG, ring) + _shape('circle cx="%d" cy="10" r="5.5"' % (36 - on_x), ring, ring), 20))
			t.set_icon("checked" + end + way, "CheckButton", _icon(36, _shape('rect x="1" y="1" width="34" height="18" rx="9"', fill, fill) + _shape('circle cx="%d" cy="10" r="5.5"' % on_x, mark, mark), 20))
	t.set_color("font_color", "Label", INK)
	t.set_color("font_color", "PopupMenu", INK)
	t.set_color("font_hover_color", "PopupMenu", INK)
	t.set_color("font_disabled_color", "PopupMenu", Color(MUTED, 0.6))
	t.set_stylebox("hover", "PopupMenu", box(SELECT, 4, 4))
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, "MenuBar", INK)
	t.set_color("font_disabled_color", "MenuBar", Color(MUTED, 0.6))
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var item := box(BG if state in ["normal", "disabled"] else SELECT, 5, 4)
		item.content_margin_left = 10
		item.content_margin_right = 10
		t.set_stylebox(state, "MenuBar", item)
	t.set_color("caret_color", "LineEdit", INK)
	t.set_color("caret_color", "TextEdit", INK)
	t.set_color("default_color", "RichTextLabel", INK)
	t.set_stylebox("panel", "TooltipPanel", box(RAISED, 6, 4, LINE))
	t.set_color("font_color", "TooltipLabel", INK)
	t.set_color("font_hovered_color", "TabContainer", INK)
	t.set_color("font_hovered_color", "ItemList", INK)
	t.set_color("font_hovered_selected_color", "ItemList", INK)
	t.set_color("font_hovered_color", "Tree", INK)
	t.set_stylebox("panel", "PanelContainer", box(PANEL, 10))
	t.set_stylebox("panel", "Tree", box(PANEL, 6))
	t.set_stylebox("panel", "ItemList", box(PANEL, 6))
	for type in ["Tree", "ItemList"]:
		t.set_color("font_color", type, INK)
		t.set_color("font_selected_color", type, INK)
		for s in ["selected", "selected_focus"]:
			t.set_stylebox(s, type, box(SELECT, 3, 4))
		var none := StyleBoxEmpty.new()
		none.set_content_margin_all(6)
		t.set_stylebox("focus", type, none)
	t.set_constant("v_separation", "Tree", 5)
	t.set_constant("draw_relationship_lines", "Tree", 0)
	t.set_constant("draw_guides", "Tree", 0)
	for type in ["LineEdit", "TextEdit"]:
		t.set_stylebox("normal", type, box(BG, 8, 5, LINE))
		var f := box(Color.TRANSPARENT, 8, 5, TINT)
		f.draw_center = false
		t.set_stylebox("focus", type, f)
		t.set_color("font_color", type, INK)
		t.set_color("font_placeholder_color", type, MUTED)
	t.set_stylebox("panel", "TabContainer", box(BG, 0, 0))
	t.set_stylebox("tab_selected", "TabContainer", _tab(RAISED, TINT))
	t.set_stylebox("tab_unselected", "TabContainer", _tab(BG, Color.TRANSPARENT))
	t.set_stylebox("tab_hovered", "TabContainer", _tab(PANEL, LINE))
	t.set_stylebox("tab_disabled", "TabContainer", _tab(BG, Color.TRANSPARENT))
	t.set_color("font_selected_color", "TabContainer", INK)
	t.set_color("font_unselected_color", "TabContainer", MUTED)
	t.set_stylebox("panel", "PopupMenu", box(RAISED, 8, 5, LINE))
	t.set_constant("v_separation", "PopupMenu", 8)
	t.set_stylebox("panel", "AcceptDialog", box(PANEL, 16, 0))
	return t


static func _shape(shape: String, fill: Color, line: Color) -> String:
	return '<%s fill="#%s" fill-opacity="%.2f" stroke="#%s" stroke-opacity="%.2f" stroke-width="1.3"/>' % [
		shape, fill.to_html(false), fill.a, line.to_html(false), line.a]


static func _icon(width: int, shapes: String, height := 16) -> Texture2D:
	return DPITexture.create_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d">%s</svg>' % [width, height, shapes])


static func _tab(color: Color, line: Color) -> StyleBoxFlat:
	var s := box(color, 8, 0)
	s.content_margin_left = 18
	s.content_margin_right = 18
	s.border_color = line
	s.border_width_top = 2 if line.a > 0 else 0
	return s


static func label(text: String, color := INK, size := 14, wrap := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", size)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 60
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


static func button(text: String, action: Callable, primary := false, tip := "") -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	if primary:
		b.theme_type_variation = "Primary"
	b.pressed.connect(action)
	return b


static func row(items: Array, gap := 8) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", gap)
	for i in items:
		h.add_child(i)
	return h


static func column(items: Array, gap := 8) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", gap)
	for i in items:
		v.add_child(i)
	return v


static func grow(c: Control, ratio := 1.0) -> Control:
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.size_flags_stretch_ratio = ratio
	return c


static func panel(child: Control, color := PANEL, margin := 10) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(color, margin))
	p.add_child(child)
	return p


static func clear(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


## Shortens text to a width, ending in "…" instead of half a letter.
static func fit(font: Font, text: String, width: float, size: int) -> String:
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
		return text
	var low := 0
	var high := text.length()
	while low < high:
		var mid := (low + high + 1) / 2
		if font.get_string_size(text.left(mid) + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
			low = mid
		else:
			high = mid - 1
	return text.left(low).strip_edges(false) + "…"


static func bytes(n: int) -> String:
	return String.humanize_size(n)


static func code_color(code: String) -> Color:
	return {"A": GOOD, "?": GOOD, "D": BAD, "R": SIDE_A, "C": SIDE_A}.get(code, ACCENT)


static func code_word(code: String) -> String:
	return {"A": "added", "?": "new", "D": "deleted", "R": "renamed", "C": "copied", "T": "type"}.get(code, "edited")
