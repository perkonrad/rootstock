extends RefCounted
## Colour schemes, usable in light and dark. The colour choices come from Innoscope, which
## picked them from Figma's public lists of colour schemes and combinations.

## name, accent, attention colour, then colours for branches in the graph.
const LIST := [
	["Default", "", "", []],
	["Ocean Ruby", "005BB3", "F86A38", ["005BB3", "F86A38", "029456", "D8226C", "B2DAE4"]],
	["Tropical Heat", "00CEC8", "EB4203", ["00CEC8", "FF9C5F", "EB4203", "FCEFC3", "097C87"]],
	["Celestial", "2323FF", "FFBD24", ["2323FF", "FFBD24", "807D52", "FFF224", "C04AFF"]],
	["Hibiscus Aura", "5848B3", "DD3027", ["EA44D4", "DD3027", "5848B3", "733D6F", "F86A38"]],
	["Sapphire Nightfall", "0474C4", "FC9C44", ["0474C4", "A8C4EC", "5379AE", "06457F", "2C444C"]],
	["Jade Pebble", "6C8480", "BC6C50", ["7B9669", "6C8480", "BAC8B1", "404E3B", "E6E6E6"]],
	["Fireside", "B8210F", "DC8236", ["E76814", "B8210F", "DC8236", "714236", "D8D4BC", "891A10"]],
	["Neon Jungle", "38A711", "F23598", ["89F336", "F23598", "A835F2", "38A711"]],
	["Retro Calm", "5C9E98", "D99E82", ["81D8D0", "D99E82", "D7D982", "AE82D9"]],
	["Amethyst Dawn", "472F5B", "DCCE40", ["C4AEF4", "DCCE40", "CCA4B4", "472F5B", "341C67"]],
]


static func names() -> Array:
	return LIST.map(func(s): return s[0])


static func find(name: String) -> Array:
	for s in LIST:
		if s[0] == name:
			return s
	return LIST[0]


static func _light(c: Color) -> float:
	var l := c.srgb_to_linear()
	return 0.2126 * l.r + 0.7152 * l.g + 0.0722 * l.b


## WCAG contrast, from 1 (identical) to 21 (black on white).
static func contrast(a: Color, b: Color) -> float:
	var x := _light(a) + 0.05
	var y := _light(b) + 0.05
	return maxf(x, y) / minf(x, y)


## Moves a colour away from the background, keeping its hue, until it can be read there.
static func readable(c: Color, on: Color, ratio: float) -> Color:
	var darker := _light(on) > 0.4
	for i in 60:
		if contrast(c, on) >= ratio:
			break
		c = Color.from_hsv(c.h, minf(c.s * 1.02, 1.0), c.v * 0.95) if darker else c.lerp(Color.WHITE, 0.05)
	return c


static func ink_on(c: Color) -> Color:
	return Color.WHITE if contrast(Color.WHITE, c) >= 4.5 or contrast(Color.WHITE, c) > contrast(Color.BLACK, c) else Color.BLACK


## Colours that stay apart from each other: the scheme's own first, then spares.
static func distinct(wanted: Array, spare: Array, on: Color) -> Array:
	var out := []
	for group in [[wanted, 0.16], [spare, 0.3]]:
		for w in group[0]:
			var c := readable(Color(w), on, 3.0)
			if out.size() < 8 and out.all(func(o): return Vector3(o.r - c.r, o.g - c.g, o.b - c.b).length() >= group[1]):
				out.append(c)
	return out
