@tool
extends RefCounted
## Reads, writes and attaches GDScript and shader files, and checks every
## script in the game for errors without running it: `editor.script.read`,
## `.write`, `.errors` and `.attach`. `editor.script.scan` has the editor read
## the project's files as they are on disk, for a run that reads the global
## class list the editor writes.
##
## A write is one action in the editor's undo history, named "Flockbay: Write
## <file>": Ctrl+Z puts the previous text back, or removes a file the write
## made. After a GDScript write the script is reloaded in the editor and every
## error Godot reports is returned with its file and line. A shader is
## compiled the way the game's renderer compiles it, which is when something
## draws it: it is loaded from disk on its own (the editor's copy untouched)
## and drawn once on a 1x1 SubViewport by the node its shader_type needs (a
## quad, a ColorRect, a GPUParticles3D, a sky, a fog volume), and every error
## Godot reports for it while that frame is drawn comes back with its file and
## line. An include is compiled inside every shader of the game that includes
## it.
##
## An agent's own file tools write the same files. The check walks the folders
## on disk, so a script written either way is seen. What is Flockbay's own is
## never written and never checked (`policy.gd`).
##
## A script written outside Godot is unknown to the editor until it scans: its
## `class_name` is in no list, and every script that names that class fails to
## parse with "Could not find type". The editor scans by itself only when its
## window comes back to the front, which an agent's writes never cause, so the
## check scans first and waits for that scan to land.

const TOPIC := "script"
## The verbs that change nothing before their last wait: a request for one
## that Godot cancelled is asked again (`agent.gd`).
const ASK_AGAIN := ["errors", "scan"]

const FbUtil := preload("util.gd")
const FbPaths := preload("paths.gd")
const FbCodec := preload("codec.gd")
const FbScene := preload("scene_edit.gd")
const FbPolicy := preload("policy.gd")
## Extends Godot 4.5's Logger: made through FbCompat.new_capture.
const ERROR_CAPTURE := "res://addons/flockbay_editor/agent/error_capture.gd"
const FbCompat := preload("../editor_compat.gd")

const SCRIPT_EXTENSIONS := ["gd", "gdshader", "gdshaderinc"]
const SHADER_EXTENSIONS := ["gdshader", "gdshaderinc"]
## The most one read returns, as the app's own read with no editor open.
const READ_MOST_MB := 4
const READ_MOST_BYTES := READ_MOST_MB * 1024 * 1024
## The most tab levels a run of leading spaces in an edit is read as.
const EDIT_TAB_LEVELS_MOST := 32
const NOT_A_SCRIPT := "%s is not a script: flockbay_script_write writes .gd, .gdshader, .gdshaderinc and .cs files. Change a scene with flockbay_node_add and flockbay_node_set, a resource with flockbay_resource_set, and project settings with flockbay_set_project_settings."
## Frames drawn before a shader's compile is read: the first draw compiles it.
const SHADER_DRAWS := 2
## Process frames a shader's draw is waited for before the answer says it did
## not come.
const SHADER_FRAMES_MOST := 240

## How long a scan is waited for before the answer goes without it. Below the
## app's own wait on a headless run's scan, so the editor says it first.
const SCAN_PATIENCE_MSEC := 120000
## At most this many scripts the editor has not read are named in an answer.
const BEHIND_NAMED_MOST := 20

## A top-level `class_name`, after any annotations on its line or the lines
## before it (`@tool`, `@icon("…")`).
var _class_name_line := RegEx.create_from_string(
	"(?m)^(?:@[A-Za-z_]\\w*(?:\\([^)\\n]*\\))?\\s*)*class_name\\s+([A-Za-z_]\\w*)"
)

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()

## What Godot reported while the last write's text was reloaded. The write
## runs inside the undo action, so its errors are left here for the answer.
var _last_errors: Array = []


func _init(_host: EditorPlugin) -> void:
	pass


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"read":
			return read(params)
		"write":
			return await write(params)
		"errors":
			return await errors(params)
		"scan":
			return await scan()
		"attach":
			return attach(params)
	return FbUtil.error("unknown_method", "The editor has no script request called %s." % verb)


## Any text file in the game: a script, a scene or resource saved as text,
## project.godot, JSON, a config or a note. A binary file, a folder and a file
## over the read limit are refused with the tool that reads them instead.
func read(params: Dictionary) -> Variant:
	var path: Variant = FbPaths.to_project_path(str(params.get("path", "")))
	if FbUtil.is_error(path):
		return path
	if path == "res://" or DirAccess.dir_exists_absolute(path):
		return FbUtil.error("not_a_file", "%s is a folder. flockbay_project_files lists the files in it." % path)
	if not FileAccess.file_exists(path):
		return FbUtil.error("not_found", "There is no file at %s." % path)
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return FbUtil.error("not_found", "Godot could not open %s (error %d)." % [path, FileAccess.get_open_error()])
	var size := file.get_length()
	if size > READ_MOST_BYTES:
		file.close()
		return FbUtil.error("too_large", "%s is larger than the %d MB one read returns." % [path, READ_MOST_MB])
	var bytes := file.get_buffer(size)
	file.close()
	if bytes.find(0) != -1:
		var type := str(EditorInterface.get_resource_filesystem().get_file_type(path))
		return FbUtil.error("not_text", not_text_words(path, type, FileAccess.file_exists(path + ".import")))
	var source := bytes.get_string_from_utf8()
	return {"path": path, "source": source, "lines": source.count("\n") + 1}


## Why a binary file has no source to read, and the tool that reads what Godot
## makes of it: an imported model, another imported asset, a binary scene, or
## a binary resource. The app says the same with no editor open.
static func not_text_words(path: String, type: String, imported: bool) -> String:
	var what := " (%s)" % type if type != "" else ""
	var instead := "flockbay_resource_read reads its class and properties."
	if imported and type == "PackedScene":
		instead = "flockbay_model_read reads the model (bounds, meshes, materials, animations), and flockbay_import_settings its import settings."
	elif imported:
		instead = "flockbay_resource_read reads the resource Godot imports from it, and flockbay_import_settings its import settings."
	elif type == "PackedScene":
		instead = "flockbay_scene_open opens it, and flockbay_scene_tree reads its nodes."
	return "%s is a binary file%s, not text, so it has no source to read. %s" % [path, what, instead]


func write(params: Dictionary) -> Variant:
	var path: Variant = FbPaths.to_project_path(str(params.get("path", "")))
	if FbUtil.is_error(path):
		return path
	if not str(path).get_extension().to_lower() in SCRIPT_EXTENSIONS:
		return FbUtil.error("bad_path", NOT_A_SCRIPT % path)
	var refused: Variant = policy.refuse_path(path)
	if refused != null:
		return refused
	var existed := FileAccess.file_exists(path)
	var old := FileAccess.get_file_as_string(path) if existed else ""

	var source: String
	if params.get("content") is String:
		source = params["content"]
	elif params.get("edits") is Array:
		if not existed:
			return FbUtil.error("not_found", "There is no file at %s to edit. Pass content to create it." % path)
		var edited: Variant = apply_edits(old, params["edits"], path)
		if FbUtil.is_error(edited):
			return edited
		source = edited
	else:
		return FbUtil.error("bad_request", "Pass content (the whole file) or edits (a list of {old, new} replacements).")

	var is_shader: bool = path.get_extension().to_lower() in SHADER_EXTENSIONS
	if existed and source == old:
		var again: Array = await _shader_errors(path) if is_shader else _reload(path, source)
		return {"path": path, "created": false, "unchanged": true, "lines": source.count("\n") + 1, "errors": again}

	# The history is the editor's global one: a file belongs to no scene.
	var ur := FbScene.undo_redo()
	FbCompat.create_action(ur, FbScene.action(params, "Write %s" % path.get_file()), UndoRedo.MERGE_DISABLE, null, false, false)
	ur.add_do_method(self, "_write_text", path, source)
	if existed:
		ur.add_undo_method(self, "_write_text", path, old)
	else:
		ur.add_undo_method(self, "_remove_file", path)
	ur.commit_action()
	var reported: Array = await _shader_errors(path) if is_shader else _last_errors
	return {"path": path, "created": not existed, "lines": source.count("\n") + 1, "errors": reported}


## Parses and compiles GDScript as the editor would load it, and returns every
## error with its file and line. With no `path`, every GDScript file in the
## game, `res://addons` left out unless `include_addons`. A `.gd` path is that
## script; a folder, the GDScript under it; a scene or resource, the GDScript
## it uses, its own and that of the scenes and resources it pulls in. The C#
## files a path holds or uses are named, not checked: the app builds the
## game's C#. Shaders are compiled with the scripts (`shaders` names them): a
## shader path is that shader, an include every shader that includes it, and
## the whole game, a folder or a scene its shaders. What is Flockbay's own is
## always left out.
##
## GDScript is checked after the editor has scanned the project's files, so a
## class a script declares is known to every script that names it. A scan that
## does not land in time is said in the answer (`scan_landed`, and the checked
## scripts the editor has not read as they are on disk), and the check goes on.
func errors(params: Dictionary) -> Variant:
	var refused: Variant = policy.refuse_before_arrival()
	if refused != null:
		return refused
	var include_addons := bool(params.get("include_addons", false))
	var asked := str(params.get("path", ""))
	var landed := true
	if not asked.get_extension().to_lower() in ["cs", "gdshader", "gdshaderinc"]:
		landed = await _scan_and_wait()
	var unsaved := _unsaved_scripts()
	if asked == "":
		var every := PackedStringArray()
		var shaders := PackedStringArray()
		_collect_scripts("res://", include_addons, every, PackedStringArray(), shaders)
		var found := _check_all(every, unsaved)
		found.append_array(await _shaders_errors(shaders))
		return _with_scan({
			"checked": every.size(),
			"errors": found,
			"shaders": shaders,
			"addons_skipped": not include_addons,
		}, every, landed)

	var path: Variant = FbPaths.to_project_path(asked)
	if FbUtil.is_error(path):
		return path
	refused = policy.refuse_path(path)
	if refused != null:
		return refused
	var scripts := PackedStringArray()
	var csharp := PackedStringArray()
	var used_shaders := PackedStringArray()
	if DirAccess.dir_exists_absolute(path):
		var folder: String = path if path.ends_with("/") else path + "/"
		# A folder inside res://addons was asked for by name.
		_collect_scripts(folder, include_addons or folder.begins_with("res://addons/"), scripts, csharp, used_shaders)
		var in_folder := _check_all(scripts, unsaved)
		in_folder.append_array(await _shaders_errors(used_shaders))
		return _with_scan({
			"checked": scripts.size(),
			"errors": in_folder,
			"folder": folder,
			"csharp": csharp,
			"shaders": used_shaders,
		}, scripts, landed)
	if not FileAccess.file_exists(path):
		return FbUtil.error("not_found", "There is no file at %s." % path)
	match path.get_extension().to_lower():
		"gd":
			return _with_scan({"checked": 1, "errors": _check(path, unsaved)}, PackedStringArray([path]), landed)
		"cs":
			return {"checked": 0, "errors": [], "csharp": PackedStringArray([path])}
		"gdshader", "gdshaderinc":
			return {"checked": 0, "errors": await _shader_errors(path), "shaders": PackedStringArray([path])}
	var missing := PackedStringArray()
	_collect_used_scripts(path, scripts, csharp, missing, {}, used_shaders)
	var in_use := _check_all(scripts, unsaved)
	in_use.append_array(await _shaders_errors(used_shaders))
	return _with_scan({
		"checked": scripts.size(),
		"errors": in_use,
		"shaders": used_shaders,
		"uses": path,
		"type": str(EditorInterface.get_resource_filesystem().get_file_type(path)),
		"scripts": scripts,
		"csharp": csharp,
		"missing": missing,
	}, scripts, landed)


## Has the editor scan the project's files and waits for the scan to land, so
## its file list, its global script classes and the class list it writes to
## `.godot/global_script_class_cache.cfg` hold what is on disk. Answers the
## project's folder, whether the scan landed, and, when it did not, every
## GDScript file the editor has not read as it is on disk.
func scan() -> Dictionary:
	var landed: bool = await _scan_and_wait()
	var answer := {"projectPath": ProjectSettings.globalize_path("res://"), "landed": landed}
	if not landed:
		var every := PackedStringArray()
		_collect_scripts("res://", true, every)
		var behind := _not_read_yet(every)
		answer["unscanned"] = behind.size()
		answer["unscanned_scripts"] = behind.slice(0, BEHIND_NAMED_MOST)
	return answer


## The answer as it is when the scan landed; when it did not, with how many of
## `checked` the editor has not read yet and the first of them by name.
func _with_scan(answer: Dictionary, checked: PackedStringArray, landed: bool) -> Dictionary:
	if landed:
		return answer
	var behind := _not_read_yet(checked)
	answer["scan_landed"] = false
	answer["unscanned"] = behind.size()
	answer["unscanned_scripts"] = behind.slice(0, BEHIND_NAMED_MOST)
	return answer


## Starts a scan of the project's files and waits until it has landed:
## `sources_changed`, which EditorFileSystem emits at the end of every scan
## once it has applied what it found, global script classes included. Not
## `is_scanning()` alone: it turns false in the scan thread, before anything is
## applied. A scan already running may have listed the folders before the
## files were written, so it is let land first and this one starts after it.
## False when no scan of its own landed within SCAN_PATIENCE_MSEC.
func _scan_and_wait() -> bool:
	var filesystem := EditorInterface.get_resource_filesystem()
	var tree := Engine.get_main_loop() as SceneTree
	var deadline := Time.get_ticks_msec() + SCAN_PATIENCE_MSEC
	# Its own scan, never one started inside another request's.
	var turn: RefCounted = await FbUtil.scan_turn(tree, deadline)
	if turn == null:
		return false
	var lands := {"count": 0}
	var on_landed := func(_sources_exist: bool) -> void: lands["count"] += 1
	filesystem.sources_changed.connect(on_landed)
	var landed := false
	while filesystem.is_scanning() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	while Time.get_ticks_msec() < deadline:
		var before: int = lands["count"]
		filesystem.scan()
		if filesystem.is_scanning():
			while lands["count"] == before and Time.get_ticks_msec() < deadline:
				await tree.process_frame
			landed = lands["count"] > before
			break
		# scan() said no: the scan before it has ended in its thread and is not
		# applied yet. Asked again on the next frame.
		await tree.process_frame
	filesystem.sources_changed.disconnect(on_landed)
	return landed


## The scripts in `paths` the editor has not read as they are on disk: not in
## its file list, or declaring another `class_name` than the one it holds.
func _not_read_yet(paths: PackedStringArray) -> PackedStringArray:
	var filesystem := EditorInterface.get_resource_filesystem()
	var behind := PackedStringArray()
	for path in paths:
		var folder := filesystem.get_filesystem_path(path.get_base_dir())
		var index := folder.find_file_index(path.get_file()) if folder != null else -1
		if index < 0 or folder.get_file_script_class_name(index) != _declared_class_name(path):
			behind.append(path)
	return behind


## The `class_name` the script on disk declares, or "".
func _declared_class_name(path: String) -> String:
	var found := _class_name_line.search(FileAccess.get_file_as_string(path))
	return found.get_string(1) if found != null else ""


## Checks each script, and gives every error once: a script's errors can also
## surface while checking a script that uses it.
func _check_all(paths: PackedStringArray, unsaved: PackedStringArray) -> Array:
	var found := []
	var seen := {}
	for path in paths:
		for error in _check(path, unsaved):
			var key := "%s:%s:%s" % [error.get("file", ""), error.get("line", 0), error.get("message", "")]
			if not seen.has(key):
				seen[key] = true
				found.append(error)
	return found


## Walks the folders on disk rather than the editor's file list, so scripts
## written outside Godot since its last scan are included. Hidden folders
## (Godot's `.godot` among them) and folders Godot ignores (`.gdignore`) are
## skipped, as the editor skips them. C# files go to `csharp`, shaders (not
## includes, which compile inside them) to `shaders`.
func _collect_scripts(dir_path: String, include_addons: bool, out: PackedStringArray, csharp := PackedStringArray(), shaders := PackedStringArray()) -> void:
	if not include_addons and dir_path == "res://addons/":
		return
	if dir_path != "res://" and policy.refuse_path(dir_path) != null:
		return
	if FileAccess.file_exists(dir_path + ".gdignore"):
		return
	for file in DirAccess.get_files_at(dir_path):
		if policy.refuse_path(dir_path + file) != null:
			continue
		match file.get_extension().to_lower():
			"gd":
				out.append(dir_path + file)
			"cs":
				csharp.append(dir_path + file)
			"gdshader":
				shaders.append(dir_path + file)
	for sub in DirAccess.get_directories_at(dir_path):
		if not sub.begins_with("."):
			_collect_scripts(dir_path + sub + "/", include_addons, out, csharp, shaders)


## The script files a scene or resource uses, read from the files it names:
## its own scripts and those of every scene and resource it pulls in, each
## once. A named file that is not on disk goes to `missing`, a shader to
## `shaders`. What is Flockbay's own is left out, as everywhere.
func _collect_used_scripts(path: String, scripts: PackedStringArray, csharp: PackedStringArray, missing: PackedStringArray, seen: Dictionary, shaders := PackedStringArray()) -> void:
	if seen.has(path):
		return
	seen[path] = true
	for dependency in ResourceLoader.get_dependencies(path):
		var used: String = dependency.get_slice("::", 2) if dependency.contains("::") else dependency
		if used.begins_with("uid://"):
			used = FbCompat.uid_path(used)
		if not used.begins_with("res://") or policy.refuse_path(used) != null:
			continue
		var extension := used.get_extension().to_lower()
		if extension in ["gd", "cs"] and not FileAccess.file_exists(used):
			if not used in missing:
				missing.append(used)
		elif extension == "gd":
			if not used in scripts:
				scripts.append(used)
		elif extension == "cs":
			if not used in csharp:
				csharp.append(used)
		elif extension == "gdshader":
			if not used in shaders and FileAccess.file_exists(used):
				shaders.append(used)
		else:
			_collect_used_scripts(used, scripts, csharp, missing, seen, shaders)


func _unsaved_scripts() -> PackedStringArray:
	return FbCompat.unsaved_scripts(EditorInterface.get_script_editor())


## Checks one script. A script with unsaved changes in the script editor is
## checked as the editor has it; any other is read from disk first, so edits
## made outside Godot are seen.
func _check(path: String, unsaved: PackedStringArray) -> Array:
	if path in unsaved and ResourceLoader.has_cached(path):
		var script := ResourceLoader.load(path) as GDScript
		return _reload(path, script.source_code) if script != null else []
	return _reload(path, FileAccess.get_file_as_string(path))


func attach(params: Dictionary) -> Variant:
	var refused: Variant = policy.refuse_before_arrival()
	if refused != null:
		return refused
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	refused = policy.refuse_scene(root)
	if refused != null:
		return refused
	var node_path := str(params.get("node", "."))
	var found: Variant = FbScene.find_node(root, node_path)
	if FbUtil.is_error(found):
		return found
	var node: Node = found

	var script: Variant = null
	var requested := str(params.get("script", ""))
	if requested != "":
		script = FbCodec.load_resource(requested, PackedStringArray(["Script"]), "script")
		if FbUtil.is_error(script):
			return script
		if script is GDScript:
			FbScene.sync_script_from_disk(script, (script as Script).resource_path)
		var base := str((script as Script).get_instance_base_type())
		if base != "" and not node.is_class(base):
			return FbUtil.error("bad_value", "%s extends %s, so it cannot go on %s, which is a %s." % [
				(script as Script).resource_path, base, FbScene.display_path(root, node), node.get_class()])
	var old: Variant = node.get_script()

	var ur = FbScene.changes_for(root)
	var label := "Detach script from %s" % node.name if script == null else "Attach %s to %s" % [requested.get_file(), node.name]
	ur.create_action(FbScene.action(params, label), UndoRedo.MERGE_DISABLE, root)
	ur.add_do_property(node, "script", script)
	ur.add_undo_property(node, "script", old)
	ur.commit_action()
	return {
		"node": FbScene.display_path(root, node),
		"script": (script as Script).resource_path if script != null else "",
		"saved": FbScene.save(root),
	}


## The text with every `{old, new}` replacement applied in order, or a failure
## that says which one did not match. Nothing is written until all have. An
## old text that is not in the file as written is matched again with its line
## breaks and indentation read as the file's (`tolerate_whitespace`), and the
## new text goes in written the file's way. The app edits the same way with no
## editor open.
static func apply_edits(text: String, edits: Array, path: String) -> Variant:
	var result := text
	for i in edits.size():
		var edit: Variant = edits[i]
		if not edit is Dictionary or not edit.get("old") is String or not edit.get("new") is String:
			return FbUtil.error("bad_request", "Edit %d must be {\"old\": text, \"new\": text}. Nothing was changed." % (i + 1))
		var find: String = edit["old"]
		if find == "":
			return FbUtil.error("bad_request", "Edit %d has empty old text. Nothing was changed." % (i + 1))
		var every := bool(edit.get("all", false))
		var count := result.count(find)
		if count == 0:
			var tolerated := tolerate_whitespace(result, find, edit["new"], every)
			if tolerated.has("made"):
				result = tolerated["made"]
				continue
			if tolerated.has("ambiguous"):
				return FbUtil.error("ambiguous", "Edit %d: with its line endings and indentation read as the file's, the old text appears %d times in %s. Include more surrounding lines, or pass all: true. Nothing was changed." % [i + 1, tolerated["ambiguous"], path])
			return FbUtil.error("not_found", _missing_edit_words(i + 1, path, result, find, tolerated["differences"]))
		if count > 1 and not every:
			return FbUtil.error("ambiguous", "Edit %d: the old text appears %d times in %s. Include more surrounding lines, or pass all: true. Nothing was changed." % [i + 1, count, path])
		result = result.replace(find, edit["new"])
	return result


## Why an edit's old text is not in the file: how its whitespace differs from
## the file's, when it does, and the lines its first line is at, its
## indentation aside.
static func _missing_edit_words(number: int, path: String, text: String, find: String, differences: PackedStringArray) -> String:
	var whitespace := ""
	if not differences.is_empty():
		whitespace = ", even with its line endings and indentation read as the file's (%s)" % "; ".join(differences)
	var found := _first_line_found_at(text, find)
	var hint := " Its first line is not in the file either."
	if found.size() == 1:
		hint = " Its first line, indentation aside, is line %d of the file." % found[0]
	elif found.size() > 1:
		var lines := PackedStringArray()
		for line in found:
			lines.append(str(line))
		hint = " Its first line, indentation aside, is at lines %s of the file." % ", ".join(lines)
	return "Edit %d: the old text is not in %s%s.%s Nothing was changed. Read the file again with flockbay_script_read and copy the lines exactly." % [number, path, whitespace, hint]


## The lines of `text` (counted from 1, at most three) whose words are the old
## text's first line, its indentation aside.
static func _first_line_found_at(text: String, find: String) -> PackedInt32Array:
	var found := PackedInt32Array()
	var first := ""
	for line in find.split("\n"):
		if line.strip_edges() != "":
			first = line.strip_edges()
			break
	if first == "":
		return found
	var lines := text.split("\n")
	for i in lines.size():
		if lines[i].strip_edges() == first:
			found.append(i + 1)
			if found.size() >= 3:
				break
	return found


## One edit whose old text is not in the file as written, made with the old
## and new text's line breaks and leading indentation read as the file's:
## CRLF or LF, tabs or spaces. Taken when that reading of the old text is in
## the file once, or at least once with `every`. Spaces read as tabs try each
## width the old text's indentation allows, widest first, since nothing in a
## file indented with tabs says how wide its author's tab was; tabs read as
## spaces use the file's own indent widths. Answers `{"made": text}`,
## `{"ambiguous": count}`, or `{"differences": [words]}`, how the old text's
## whitespace differs from the file's (none when it does not).
static func tolerate_whitespace(text: String, find: String, replacement: String, every: bool) -> Dictionary:
	var ending := _line_ending(text)
	var old_lines := _with_line_ending(find, ending)
	var new_lines := _with_line_ending(replacement, ending)
	var differences := PackedStringArray()
	var readings := []
	if old_lines != find:
		differences.append("the file has CRLF line endings and the old text LF" if ending == "\r\n" else "the file has LF line endings and the old text CRLF")
		readings.append([old_lines, new_lines])
	var in_file := _indents(text)
	var in_old := _indents(old_lines)
	var file_tabs: int = in_file["tabs"]
	var file_spaces: Array = in_file["spaces"]
	var old_spaces: Array = in_old["spaces"]
	if file_tabs > 0 and file_tabs >= file_spaces.size() and not old_spaces.is_empty():
		differences.append("the file indents with tabs and the old text with spaces")
		var unit := 0
		for spaces: int in old_spaces:
			unit = _common_divisor(unit, spaces)
		for width in range(unit, 0, -1):
			if unit % width == 0 and unit <= width * EDIT_TAB_LEVELS_MOST:
				readings.append([_spaces_as_tabs(old_lines, width), _spaces_as_tabs(new_lines, width)])
	elif not file_spaces.is_empty() and file_spaces.size() > file_tabs and int(in_old["tabs"]) > 0:
		var narrowest: int = file_spaces.min()
		var unit := 0
		for spaces: int in file_spaces:
			unit = _common_divisor(unit, spaces)
		differences.append("the file indents with %d spaces and the old text with tabs" % narrowest)
		for width: int in ([narrowest] if narrowest == unit else [narrowest, unit]):
			readings.append([_tabs_as_spaces(old_lines, width), _tabs_as_spaces(new_lines, width)])
	var ambiguous := 0
	for reading: Array in readings:
		var found: int = text.count(reading[0])
		if found == 1 or (found > 1 and every):
			return {"made": text.replace(reading[0], reading[1])}
		ambiguous = maxi(ambiguous, found)
	if ambiguous > 0:
		return {"ambiguous": ambiguous}
	return {"differences": differences}


## The line break a text uses: CRLF when at least half its breaks are.
static func _line_ending(text: String) -> String:
	var crlf := text.count("\r\n")
	return "\r\n" if crlf > 0 and crlf * 2 >= text.count("\n") else "\n"


static func _with_line_ending(text: String, ending: String) -> String:
	var plain := text.replace("\r\n", "\n")
	return plain if ending == "\n" else plain.replace("\n", "\r\n")


## How many times `character` starts `line`.
static func _leading_run(line: String, character: String) -> int:
	var count := 0
	while count < line.length() and line[count] == character:
		count += 1
	return count


## `{"tabs": <how many lines start with a tab>, "spaces": [<the space count of
## each line that starts with spaces>]}`; lines of whitespace alone are left
## out.
static func _indents(text: String) -> Dictionary:
	var tabs := 0
	var spaces := []
	for line in text.split("\n"):
		if line.strip_edges() == "":
			continue
		if line.begins_with("\t"):
			tabs += 1
		elif line.begins_with(" "):
			spaces.append(_leading_run(line, " "))
	return {"tabs": tabs, "spaces": spaces}


static func _common_divisor(a: int, b: int) -> int:
	while b != 0:
		var rest := a % b
		a = b
		b = rest
	return a


## Every line's leading run of spaces as tabs, `width` spaces to a tab; what
## is left over stays spaces.
@warning_ignore("integer_division")
static func _spaces_as_tabs(text: String, width: int) -> String:
	var lines := text.split("\n")
	for i in lines.size():
		var spaces := _leading_run(lines[i], " ")
		lines[i] = "\t".repeat(spaces / width) + " ".repeat(spaces % width) + lines[i].substr(spaces)
	return "\n".join(lines)


## Every line's leading run of tabs as `width` spaces each.
static func _tabs_as_spaces(text: String, width: int) -> String:
	var lines := text.split("\n")
	for i in lines.size():
		var tabs := _leading_run(lines[i], "\t")
		lines[i] = " ".repeat(tabs * width) + lines[i].substr(tabs)
	return "\n".join(lines)


func _write_text(path: String, source: String) -> void:
	var new_folder := FbPaths.ensure_parent_dir(path)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_last_errors = [{"severity": "error", "message": "Could not write %s (error %d)." % [path, FileAccess.get_open_error()], "file": path, "line": 0}]
		return
	file.store_string(source)
	file.close()
	if new_folder:
		FbUtil.scan_soon()
	else:
		EditorInterface.get_resource_filesystem().update_file(path)
	_last_errors = _reload(path, source)
	FbCompat.reload_open_scripts(EditorInterface.get_script_editor())


func _remove_file(path: String) -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	EditorInterface.get_resource_filesystem().update_file(path)
	FbCompat.reload_open_scripts(EditorInterface.get_script_editor())


## Every error the shaders report, each once.
func _shaders_errors(shaders: PackedStringArray) -> Array:
	var found := []
	var seen := {}
	for shader in shaders:
		for error in await _shader_errors(shader):
			var key := "%s:%s:%s" % [error.get("file", ""), error.get("line", 0), error.get("message", "")]
			if not seen.has(key):
				seen[key] = true
				found.append(error)
	return found


## What compiling a shader file reports: a .gdshader on its own, a
## .gdshaderinc inside every shader of the game that includes it.
func _shader_errors(path: String) -> Array:
	if path.get_extension().to_lower() != "gdshaderinc":
		return await _compile_shader(path)
	var includers := _shaders_including(path)
	if includers.is_empty():
		return [{"severity": "warning", "message": "No shader in the game includes %s, so it was not compiled: an include compiles inside each shader that #includes it." % path.get_file(), "file": path, "line": 0, "kind": "shader"}]
	return await _shaders_errors(includers)


## The game's shaders whose text names the include's file.
func _shaders_including(path: String) -> PackedStringArray:
	var every := PackedStringArray()
	_collect_scripts("res://", true, PackedStringArray(), PackedStringArray(), every)
	var out := PackedStringArray()
	for shader in every:
		if FileAccess.get_file_as_string(shader).contains(path.get_file()):
			out.append(shader)
	return out


## Loads the shader from disk on its own, so the editor's copy is not touched,
## draws it once on a rig its shader_type needs, and answers every error Godot
## reports for it (or an include it pulls in) while that frame is drawn.
func _compile_shader(path: String) -> Array:
	var capture: Object = FbCompat.new_capture(ERROR_CAPTURE)
	FbCompat.listen(capture)
	var shader := ResourceLoader.load(path, "Shader", ResourceLoader.CACHE_MODE_IGNORE) as Shader
	if shader == null:
		FbCompat.stop_listening(capture)
		return [{"severity": "error", "message": "Godot could not load %s as a shader." % path, "file": path, "line": 0, "kind": "shader"}]
	var rig := _shader_rig(shader)
	EditorInterface.get_base_control().add_child(rig)
	var draws := {"count": 0}
	var on_draw := func() -> void: draws["count"] += 1
	RenderingServer.frame_post_draw.connect(on_draw)
	var tree := Engine.get_main_loop() as SceneTree
	var frames := 0
	while int(draws["count"]) < SHADER_DRAWS and frames < SHADER_FRAMES_MOST:
		await tree.process_frame
		frames += 1
	RenderingServer.frame_post_draw.disconnect(on_draw)
	rig.queue_free()
	FbCompat.stop_listening(capture)
	var reported := []
	for entry in capture.take():
		var file := str(entry.get("file", ""))
		if entry["kind"] == "shader" and (file == path or file.get_extension() == "gdshaderinc"):
			reported.append(entry)
	if int(draws["count"]) < SHADER_DRAWS:
		reported.append({"severity": "warning", "message": "The editor drew no frame while %s was being compiled, so its errors may be missing: bring the editor's window up and check again." % path.get_file(), "file": path, "line": 0, "kind": "shader"})
	return reported


## A 1x1 SubViewport that draws the shader the way its shader_type is used.
static func _shader_rig(shader: Shader) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1, 1)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var material := ShaderMaterial.new()
	material.shader = shader
	if shader.get_mode() == Shader.MODE_CANVAS_ITEM:
		var rect := ColorRect.new()
		rect.size = Vector2(1, 1)
		rect.material = material
		viewport.add_child(rect)
		return viewport
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, 1)
	viewport.add_child(camera)
	match shader.get_mode():
		Shader.MODE_PARTICLES:
			var particles := GPUParticles3D.new()
			particles.amount = 1
			particles.process_material = material
			particles.draw_pass_1 = QuadMesh.new()
			viewport.add_child(particles)
		Shader.MODE_SKY:
			var environment := Environment.new()
			environment.background_mode = Environment.BG_SKY
			environment.sky = Sky.new()
			environment.sky.sky_material = material
			var world := WorldEnvironment.new()
			world.environment = environment
			viewport.add_child(world)
		Shader.MODE_FOG:
			var foggy := Environment.new()
			foggy.volumetric_fog_enabled = true
			var fog_world := WorldEnvironment.new()
			fog_world.environment = foggy
			viewport.add_child(fog_world)
			var volume := FogVolume.new()
			volume.material = material
			viewport.add_child(volume)
		_:
			var mesh := MeshInstance3D.new()
			mesh.mesh = QuadMesh.new()
			mesh.material_override = material
			viewport.add_child(mesh)
	return viewport


## Loads or reloads the script so the editor uses the new text, and returns
## what Godot reported while doing it: its parse and compile errors, with file
## and line. A shader is compiled by _shader_errors instead.
func _reload(path: String, source: String) -> Array:
	if path.get_extension() != "gd":
		return []
	var capture: Object = FbCompat.new_capture(ERROR_CAPTURE)
	FbCompat.listen(capture)
	var err := OK
	if ResourceLoader.has_cached(path):
		var script := ResourceLoader.load(path) as GDScript
		if script != null:
			script.source_code = source
			err = script.reload(true)
	else:
		var loaded := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
		if loaded == null:
			err = FAILED
	FbCompat.stop_listening(capture)
	var reported := []
	for entry in capture.take():
		if entry["kind"] == "script" or entry["file"] == path:
			reported.append(entry)
	if err != OK and reported.is_empty():
		reported.append({"severity": "error", "message": "Godot could not compile the script (error %d)." % err, "file": path, "line": 0})
	return reported
