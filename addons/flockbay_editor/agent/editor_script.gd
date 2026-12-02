@tool
extends RefCounted
## `editor.editor_script.run {path}`: runs a `@tool extends EditorScript` file
## in the editor as Godot's File > Run does. The script is read from disk, made,
## and its `_run()` called once on the editor's main thread, the open scene
## being its `get_scene()`. A `_run()` that awaits runs up to its first await
## before the answer, as File > Run runs it.
##
## Everything the script does through EditorUndoRedoManager is one step of the
## editor's undo history, "Flockbay: Run <file>". The run opens that action
## before `_run()`, so each action the script commits folds into it, and Godot
## applies them all when the run commits it after `_run()` returns (Godot
## 4.7.2's nested actions). A run that made no undoable change still leaves
## that step, and undoing it changes nothing.
##
## The answer carries what the script printed and every error and warning
## Godot reported, with file and line. It says whether the open scene changed
## inside the undo step, and whether it changed outside it, directly, which
## Ctrl+Z cannot take back. It lists the files under res:// the script made,
## changed or removed, read from the disk before and after (modified time,
## and the MD5 of files touched in the last seconds; dot folders such as
## .godot are not read). Any of Flockbay's own files among them, and its own
## open scene, are named after the fact, not prevented. The open scene is
## saved after a change, as every editor tool saves, unless it is Flockbay's
## own.

const TOPIC := "editor_script"

const FbUtil := preload("util.gd")
const FbCompat := preload("../editor_compat.gd")
const FbPaths := preload("paths.gd")
const FbPolicy := preload("policy.gd")
const FbScene := preload("scene_edit.gd")

## The most printed lines and reported errors an answer carries, and the most
## files it names in each list.
const OUTPUT_LINES_MOST := 400
const ERRORS_MOST := 200
const FILES_NAMED_MOST := 200
## Files modified this many seconds before a snapshot or later are also read
## for their MD5: the modified time counts whole seconds.
const RECENT_SECONDS := 2
## How long the editor's scan after a file change is waited for.
const SCAN_PATIENCE_MSEC := 30000

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()


## Extends Godot 4.5's Logger: made through FbCompat.new_capture.
const RUN_CAPTURE := "res://addons/flockbay_editor/agent/run_capture.gd"


func _init(_host: EditorPlugin) -> void:
	pass


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"run":
			return await run(params)
	return FbUtil.error("unknown_method", "The editor's EditorScript request is run, not '%s'." % verb)


func run(params: Dictionary) -> Variant:
	var refused: Variant = policy.refuse_before_arrival()
	if refused != null:
		return refused
	var asked: Variant = FbPaths.to_project_path(str(params.get("path", "")), PackedStringArray(["gd"]))
	if FbUtil.is_error(asked):
		return asked
	var path: String = asked
	if not FileAccess.file_exists(path):
		return FbUtil.error("not_found", "There is no script at %s. Write it with flockbay_script_write first." % path)

	# Read from disk every time, so a script written since its last run runs
	# as written; a copy the editor holds is compiled again from that text,
	# which reports its parse errors where a cached load would not.
	var loading := _capture()
	FbCompat.listen(loading)
	var script: GDScript = null
	if ResourceLoader.has_cached(path):
		script = ResourceLoader.load(path) as GDScript
		if script != null:
			script.source_code = FileAccess.get_file_as_string(path)
			script.reload(true)
	else:
		script = ResourceLoader.load(path, "GDScript") as GDScript
	FbCompat.stop_listening(loading)
	var shape: Variant = _unrunnable(path, script, loading.errors)
	if shape != null:
		return shape

	var manager := FbCompat.undo_redo()
	var root := EditorInterface.get_edited_scene_root()
	var scene_path := root.scene_file_path if root != null else ""
	var files_before := _files_now()
	var scene_before := _scene_print(root)
	var action := FbScene.action(params, "Run %s" % path.get_file())
	# The scene's own history when a scene is open, so the step is undone
	# with it; otherwise the editor's global history.
	manager.create_action(action, UndoRedo.MERGE_DISABLE, root if root != null else self)
	var capture := _capture()
	FbCompat.listen(capture)
	var started := Time.get_ticks_msec()
	var instance: Object = script.new()
	instance.call("_run")
	var ran_msec := Time.get_ticks_msec() - started
	FbCompat.stop_listening(capture)
	var scene_ran := _scene_print(root)
	FbCompat.listen(capture)
	manager.commit_action()
	FbCompat.stop_listening(capture)
	var scene_after := _scene_print(root)
	var files := _file_changes(files_before, _files_now())

	var result := {
		"path": path,
		"ran_msec": ran_msec,
		"output": capture.lines,
		"output_dropped": capture.dropped_lines,
		"errors": capture.errors,
		"errors_dropped": capture.dropped_errors,
		"undo_step": action,
		"scene": scene_path,
		"scene_changed_in_step": is_instance_valid(root) and scene_after != scene_ran,
		"scene_changed_directly": is_instance_valid(root) and scene_ran != scene_before,
		"files": files,
	}
	var owned: Array[String] = []
	for list in ["made", "changed", "removed"]:
		for file: String in files[list]:
			var owned_by: Variant = policy.refuse_path(file)
			if owned_by != null:
				owned.append(str(FbUtil.error_body(owned_by)["message"]))
	var current := EditorInterface.get_edited_scene_root()
	if current != root:
		result["scene_now"] = current.scene_file_path if current != null else ""
	if is_instance_valid(root) and current == root and (result["scene_changed_in_step"] or result["scene_changed_directly"]):
		var owned_scene: Variant = policy.refuse_scene(root)
		if owned_scene == null:
			result["saved"] = FbScene.save(root)
		else:
			var words := str(FbUtil.error_body(owned_scene)["message"])
			owned.append(words)
			result["saved"] = "Not saved: " + words
	result["owned"] = owned
	if not (files["made"].is_empty() and files["changed"].is_empty() and files["removed"].is_empty()):
		result["scan_landed"] = await _scan()
	return result


func _capture() -> Object:
	var capture: Object = FbCompat.new_capture(RUN_CAPTURE)
	capture.set(&"own_folder", (get_script() as Script).resource_path.get_base_dir().get_base_dir() + "/")
	capture.set(&"lines_most", OUTPUT_LINES_MOST)
	capture.set(&"errors_most", ERRORS_MOST)
	return capture


## A failure when the file cannot run as an EditorScript, in words that say
## what it needs; else null.
static func _unrunnable(path: String, script: GDScript, errors: Array[Dictionary]) -> Variant:
	if script != null and not script.is_tool() and script.get_instance_base_type() == &"EditorScript":
		return FbUtil.error("not_a_tool_script", "%s needs @tool on its first line: the editor runs only tool scripts." % path)
	if script == null or not script.can_instantiate():
		var said := PackedStringArray()
		for entry in errors:
			said.append("%s:%d %s" % [entry["file"], entry["line"], entry["message"]])
		if said.is_empty():
			said.append("Godot gave no reason.")
		return FbUtil.error("script_errors", "%s did not compile, so it was not run:\n%s" % [path, "\n".join(said)])
	if script.get_instance_base_type() != &"EditorScript":
		return FbUtil.error("not_an_editor_script", "%s extends %s, not EditorScript. A script the editor runs starts with @tool, extends EditorScript, and does its work in func _run()." % [path, script.get_instance_base_type()])
	var at: Script = script
	while at != null:
		for method in at.get_script_method_list():
			if str(method.get("name", "")) == "_run":
				return null
		at = at.get_base_script()
	return FbUtil.error("no_run", "%s has no func _run(), the function the editor calls." % path)


## The edited scene as it would be saved, in text, to tell whether it changed;
## "" with no scene open.
static func _scene_print(root: Node) -> String:
	if not is_instance_valid(root):
		return ""
	var packed := PackedScene.new()
	if packed.pack(root) != OK:
		return ""
	return var_to_str(packed.get("_bundled"))


## Every file under res:// outside dot folders: path -> [modified time, MD5 of
## a file touched in the last seconds, else ""].
func _files_now() -> Dictionary:
	var out := {}
	_read_folder("res://", out, int(Time.get_unix_time_from_system()) - RECENT_SECONDS)
	return out


func _read_folder(folder: String, into: Dictionary, recent: int) -> void:
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	for file in dir.get_files():
		if file.begins_with("."):
			continue
		var path := folder.path_join(file)
		var stamp := FileAccess.get_modified_time(path)
		into[path] = [stamp, FileAccess.get_md5(path) if stamp >= recent else ""]
	for sub in dir.get_directories():
		if not sub.begins_with("."):
			_read_folder(folder.path_join(sub), into, recent)


## {made, changed, removed}, each a sorted list of res:// paths, at most
## FILES_NAMED_MOST each, with `<list>_more` counting the rest.
static func _file_changes(before: Dictionary, after: Dictionary) -> Dictionary:
	var made: Array[String] = []
	var changed: Array[String] = []
	var removed: Array[String] = []
	for path: String in after:
		if not before.has(path):
			made.append(path)
			continue
		var was: Array = before[path]
		var now: Array = after[path]
		if was[0] != now[0] or (was[1] != "" and now[1] != "" and was[1] != now[1]):
			changed.append(path)
	for path: String in before:
		if not after.has(path):
			removed.append(path)
	var out := {}
	for pair in [["made", made], ["changed", changed], ["removed", removed]]:
		var list: Array[String] = pair[1]
		list.sort()
		out[pair[0]] = list.slice(0, FILES_NAMED_MOST)
		out[pair[0] + "_more"] = maxi(0, list.size() - FILES_NAMED_MOST)
	return out


## Has the editor scan, so files the script wrote are imported and listed;
## true when the scan landed in time.
func _scan() -> bool:
	var filesystem := EditorInterface.get_resource_filesystem()
	var tree := Engine.get_main_loop() as SceneTree
	var deadline := Time.get_ticks_msec() + SCAN_PATIENCE_MSEC
	# Its own scan, never one started inside another request's.
	var turn: RefCounted = await FbUtil.scan_turn(tree, deadline)
	if turn == null:
		return false
	var lands := {"count": 0}
	var on_landed := func() -> void: lands["count"] += 1
	filesystem.filesystem_changed.connect(on_landed)
	while filesystem.is_scanning() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	var landed := false
	while Time.get_ticks_msec() < deadline:
		var before: int = lands["count"]
		filesystem.scan()
		if filesystem.is_scanning() or lands["count"] > before:
			while lands["count"] == before and Time.get_ticks_msec() < deadline:
				await tree.process_frame
			landed = lands["count"] > before
			break
		await tree.process_frame
	filesystem.filesystem_changed.disconnect(on_landed)
	return landed
