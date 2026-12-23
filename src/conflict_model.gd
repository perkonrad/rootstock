extends RefCounted
## Splits a three-way merge into agreed text and conflicts, then builds the result.

const MARK := 31   # long markers, so ordinary "=======" lines in a file are never misread

var chunks := []   # { kind: "same", text } or { kind: "conflict", a, base, b, result, done }


func load_text(merged: String) -> bool:
	chunks.clear()
	var open := "<".repeat(MARK)
	var mid := "|".repeat(MARK)
	var split := "=".repeat(MARK)
	var close := ">".repeat(MARK)
	var part := "same"
	var buf := {"same": "", "a": "", "base": "", "b": ""}
	var pos := 0
	while pos < merged.length():
		var nl := merged.find("\n", pos)
		var end := merged.length() if nl == -1 else nl + 1
		var line := merged.substr(pos, end - pos)
		pos = end
		if part == "same" and line.begins_with(open):
			if buf.same != "":
				chunks.append({"kind": "same", "text": buf.same})
			buf = {"same": "", "a": "", "base": "", "b": ""}
			part = "a"
		elif part == "a" and line.begins_with(mid):
			part = "base"
		elif part == "base" and line.begins_with(split):
			part = "b"
		elif part == "b" and line.begins_with(close):
			chunks.append({"kind": "conflict", "a": buf.a, "base": buf.base, "b": buf.b,
				"result": "", "done": false})
			buf = {"same": "", "a": "", "base": "", "b": ""}
			part = "same"
		else:
			buf[part] += line
	if part != "same":
		chunks.clear()
		return false
	if buf.same != "":
		chunks.append({"kind": "same", "text": buf.same})
	return true


func choose(index: int, choice: String) -> void:
	var c: Dictionary = chunks[index]
	match choice:
		"a": c.result = c.a
		"b": c.result = c.b
		"ab": c.result = _join(c.a, c.b)
		"ba": c.result = _join(c.b, c.a)
	c.done = true


func set_custom(index: int, text: String) -> void:
	chunks[index].result = text
	chunks[index].done = true


func remaining() -> int:
	return chunks.filter(func(c): return c.kind == "conflict" and not c.done).size()


func conflict_count() -> int:
	return chunks.filter(func(c): return c.kind == "conflict").size()


func build() -> String:
	var parts := PackedStringArray()
	for c in chunks:
		parts.append(c.text if c.kind == "same" else c.result)
	return "".join(parts)


static func _join(x: String, y: String) -> String:
	return x + ("\n" if x != "" and y != "" and not x.ends_with("\n") else "") + y
