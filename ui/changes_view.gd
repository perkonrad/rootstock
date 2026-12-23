extends HSplitContainer

const Look := preload("res://ui/look.gd")
const DiffView := preload("res://ui/diff_view.gd")

var app
var unstaged := ItemList.new()
var staged := ItemList.new()
var unstaged_title := Look.label("", Look.MUTED, 13)
var staged_title := Look.label("", Look.MUTED, 13)
var message := TextEdit.new()
var amend := CheckBox.new()
var commit_button: Button
var diff := DiffView.new()
var current := {}
var showing := {}
var draft := ""


func _init(main) -> void:
	app = main
	name = "Changes"
	for l in [unstaged, staged]:
		l.select_mode = ItemList.SELECT_MULTI
		Look.grow(l)
	unstaged.multi_selected.connect(func(_n, _s): _show(unstaged, false))
	staged.multi_selected.connect(func(_n, _s): _show(staged, true))
	unstaged.item_activated.connect(func(_n): _stage())
	staged.item_activated.connect(func(_n): _unstage())
	unstaged_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	staged_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	message.custom_minimum_size.y = 110
	message.placeholder_text = "Describe the change. First line is the summary."
	message.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	message.text_changed.connect(_buttons)
	amend.text = "Amend last commit"
	amend.tooltip_text = "Replaces the last commit. Avoid this if you have shared it."
	amend.toggled.connect(_amend)
	commit_button = Look.button("Commit", _commit, true, "Cmd or Ctrl + Enter")
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var left := Look.column([
		Look.row([unstaged_title, Look.button("Discard…", _discard), Look.button("Stage", _stage)]), unstaged,
		Look.row([staged_title, Look.button("Unstage", _unstage)]), staged,
		message, Look.row([amend, gap, commit_button])])
	left.custom_minimum_size.x = 420
	add_child(Look.grow(left))
	add_child(Look.grow(diff, 1.5))
	diff.hunk_action.connect(_hunk)


func refresh(s: Dictionary) -> void:
	var picked := {}
	for l in [unstaged, staged]:
		for n in l.get_selected_items():
			picked[[l == staged, l.get_item_metadata(n).path]] = true
	_fill(unstaged, s.status.unstaged, false, picked)
	_fill(staged, s.status.staged, true, picked)
	unstaged_title.text = "Unstaged (%d)" % s.status.unstaged.size()
	staged_title.text = "Staged (%d)" % s.status.staged.size()
	amend.disabled = s.commits.is_empty() or s.operation != ""
	if amend.disabled:
		amend.button_pressed = false
	_buttons()
	if staged.get_selected_items().size() == 1:
		_show(staged, true)
	elif unstaged.get_selected_items().size() == 1:
		_show(unstaged, false)
	else:
		showing = {}
		diff.message("Nothing to commit. Your files match the last commit." if s.status.staged.is_empty()
			and s.status.unstaged.is_empty() else "Select a file to see what changed.")


func _fill(l: ItemList, items: Array, is_staged: bool, picked: Dictionary) -> void:
	l.clear()
	for f in items:
		var n := l.add_item("%s   %s" % [Look.code_word(f.code), f.path])
		l.set_item_metadata(n, f)
		l.set_item_custom_fg_color(n, Look.code_color(f.code))
		if picked.has([is_staged, f.path]):
			l.select(n, false)


func _chosen(l: ItemList) -> Array:
	return Array(l.get_selected_items()).map(func(n): return l.get_item_metadata(n))


## Acts on the selection, or on every file when nothing is selected.
func _targets(l: ItemList) -> Array:
	var c := _chosen(l)
	return c if not c.is_empty() else range(l.item_count).map(func(n): return l.get_item_metadata(n))


func _show(l: ItemList, is_staged: bool) -> void:
	var c := _chosen(l)
	(unstaged if is_staged else staged).deselect_all()
	if c.size() != 1:
		showing = {}
		diff.message("%d files selected." % c.size() if c.size() > 1 else "Select a file to see what changed.")
		return
	var want := {"file": c[0], "staged": is_staged}
	showing = want
	var d = await app.job("", func(): return app.repo.work_diff(c[0], is_staged))
	if d != null and showing == want:
		current = d
		diff.show_diff(d, "Unstage Hunk" if is_staged else "Stage Hunk")


func _hunk(i: int) -> void:
	var d := current
	var reverse: bool = showing.staged
	app.act("Staging", func(): return app.repo.apply_hunk(d, i, reverse))


func _stage() -> void:
	var paths := _targets(unstaged).map(func(f): return f.path)
	if not paths.is_empty():
		app.act("Staging", func(): return app.repo.stage(paths))


func _unstage() -> void:
	var paths := []
	for f in _targets(staged):
		paths.append(f.path)
		if f.old != "" and f.code == "R":
			paths.append(f.old)
	if not paths.is_empty():
		app.act("Unstaging", func(): return app.repo.unstage(paths))


func _discard() -> void:
	var list := _chosen(unstaged)
	if list.is_empty():
		app.say("Select the files to discard first.")
		return
	var names := "\n".join(list.slice(0, 8).map(func(f): return f.path)) + ("\nand %d more" % (list.size() - 8) if list.size() > 8 else "")
	if await app.confirm("Discard changes?", names + "\n\nEdits are kept as a snapshot in Recovery. New files go to the Trash.", "Discard"):
		app.act("Discarding", func(): return app.repo.discard(list))


func _amend(on: bool) -> void:
	if on:
		draft = message.text
		message.text = await app.job("", func(): return app.repo.last_message())
	else:
		message.text = draft
	_buttons()


func _buttons() -> void:
	commit_button.text = "Amend" if amend.button_pressed else "Commit"
	commit_button.disabled = message.text.strip_edges() == "" or (staged.item_count == 0 and not amend.button_pressed)


func _commit() -> void:
	if commit_button.disabled:
		return
	var text := message.text
	var am := amend.button_pressed
	if await app.act("Committing", func(): return app.repo.commit(text, am), "Committed."):
		draft = ""
		amend.set_pressed_no_signal(false)
		message.text = ""
		_buttons()


func _input(e: InputEvent) -> void:
	if e is InputEventKey and message.has_focus() and e.pressed and e.keycode == KEY_ENTER and e.is_command_or_control_pressed():
		get_viewport().set_input_as_handled()
		_commit()
