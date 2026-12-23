extends RefCounted
## Assigns each commit a column and works out the line segments that join the rows.


## commits: newest first, each { oid, parents }. Returns one row per commit:
## { col, color, top: [[from, to, color]], bottom: [[from, to, color]] }.
static func build(commits: Array) -> Array:
	var lanes: Array[String] = []   # the commit each lane is waiting for, "" when free
	var colors: Array[int] = []
	var next_color := 0
	var rows := []
	for c in commits:
		var col := lanes.find(c.oid)
		var is_tip := col == -1
		if is_tip:
			col = _free_lane(lanes, colors)
			colors[col] = next_color
			next_color += 1
		var color := colors[col]
		var top := []
		for i in lanes.size():
			if lanes[i] == "":
				continue
			if lanes[i] == c.oid:
				top.append([i, col, colors[i]])
				lanes[i] = ""
			else:
				top.append([i, i, colors[i]])
		var bottom := []
		for i in lanes.size():
			if lanes[i] != "":
				bottom.append([i, i, colors[i]])
		# The first parent keeps this lane. Lanes waiting for the same commit join at its row.
		if not c.parents.is_empty():
			lanes[col] = c.parents[0]
			colors[col] = color
			bottom.append([col, col, color])
		for p in c.parents.slice(1):
			var lane := lanes.find(p)
			if lane == -1:
				lane = _free_lane(lanes, colors)
				lanes[lane] = p
				colors[lane] = next_color
				next_color += 1
			bottom.append([col, lane, colors[lane]])
		rows.append({"col": col, "color": color, "top": top, "bottom": bottom})
		while not lanes.is_empty() and lanes[-1] == "":
			lanes.pop_back()
			colors.pop_back()
	return rows


static func _free_lane(lanes: Array[String], colors: Array[int]) -> int:
	var i := lanes.find("")
	if i == -1:
		lanes.append("")
		colors.append(0)
		i = lanes.size() - 1
	return i
