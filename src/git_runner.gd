extends RefCounted
## Runs the git executable. No shell is involved, and output is read as raw bytes.

static var git_path := ""


static func locate() -> String:
	if git_path != "":
		return git_path
	OS.set_environment("GIT_TERMINAL_PROMPT", "0")
	OS.set_environment("GIT_EDITOR", "true")
	OS.set_environment("GIT_SEQUENCE_EDITOR", "true")
	# Reading must not take the index lock, or a refresh could make a change fail.
	OS.set_environment("GIT_OPTIONAL_LOCKS", "0")
	OS.set_environment("GIT_PAGER", "cat")
	OS.set_environment("LC_ALL", "C.UTF-8" if OS.get_name() == "Linux" else "en_US.UTF-8")
	OS.set_environment("LANGUAGE", "en")
	# Apps opened from Finder don't get Homebrew's folders, which Git's helpers (LFS, GPG) need.
	if OS.get_name() == "macOS":
		var path := OS.get_environment("PATH")
		for extra in ["/usr/local/bin", "/opt/homebrew/bin"]:
			if not extra in path.split(":") and DirAccess.dir_exists_absolute(extra):
				path = extra + ":" + path
		OS.set_environment("PATH", path)
	# Apps started from a desktop often get a short PATH, so check the usual places too.
	for candidate in ["git", "/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git",
			"C:/Program Files/Git/cmd/git.exe"]:
		if candidate.is_absolute_path() and not FileAccess.file_exists(candidate):
			continue
		if OS.execute(candidate, ["--version"]) == 0:
			git_path = candidate
			break
	return git_path


## Returns { ok, code, bytes, out, err }.
static func run(dir: String, args: Array) -> Dictionary:
	if locate() == "":
		return _failure("Git was not found. Install it from git-scm.com, then restart Rootstock.")
	var full := PackedStringArray(["--no-pager",
		"-c", "core.quotepath=false", "-c", "color.ui=false",
		"-c", "gc.auto=0", "-c", "maintenance.auto=false",
		"-c", "submodule.recurse=false", "-C", dir])
	# File names after "--" are matched literally, so "*" is just a character. This stays off
	# for other commands: it makes "git stash -u" leave the untracked files behind.
	var marker := args.find("--")
	if marker != -1 and marker < args.size() - 1:
		full.insert(0, "--literal-pathspecs")
	for a in args:
		full.append(str(a))
	var pipes := OS.execute_with_pipe(git_path, full, true)
	if pipes.is_empty():
		return _failure("Git could not be started.")
	var err_pipe: FileAccess = pipes["stderr"]
	var out_pipe: FileAccess = pipes["stdio"]
	# Both pipes are drained at once, so a chatty stream can't block the other.
	var reader := Thread.new()
	reader.start(_drain.bind(err_pipe))
	var out := _drain(out_pipe)
	var err: PackedByteArray = reader.wait_to_finish()
	while OS.is_process_running(pipes["pid"]):
		OS.delay_msec(1)
	var code := OS.get_process_exit_code(pipes["pid"])
	return {
		"ok": code == 0, "code": code, "bytes": out,
		"out": "" if out.has(0) else out.get_string_from_utf8(),
		"err": err.get_string_from_utf8().strip_edges(),
	}


static func _drain(pipe: FileAccess) -> PackedByteArray:
	var all := PackedByteArray()
	while true:
		var part := pipe.get_buffer(65536)
		if part.is_empty():
			break
		all.append_array(part)
	return all


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "code": -1, "bytes": PackedByteArray(), "out": "", "err": message}


static func split_nul(bytes: PackedByteArray) -> PackedStringArray:
	var parts := PackedStringArray()
	var from := 0
	while from < bytes.size():
		var to := bytes.find(0, from)
		if to == -1:
			to = bytes.size()
		parts.append(bytes.slice(from, to).get_string_from_utf8())
		from = to + 1
	return parts
