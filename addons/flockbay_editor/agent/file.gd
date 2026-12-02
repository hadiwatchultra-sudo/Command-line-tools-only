@tool
extends RefCounted
## Moves, renames and deletes the game's files the way Godot's FileSystem dock
## does, so the editor and the UIDs keep up: `editor.file.move {from, to}` and
## `editor.file.delete {path}`, inside res:// and never on what is Flockbay's
## own (`policy.gd`).
##
## A move takes the file's `.import` and `.uid` companions with it, so every
## reference by UID keeps working, points a resource the editor holds at its
## new path, and has the editor scan. It answers the files whose text still
## names the old path: a `preload` or `load` string, project.godot, and a
## scene or resource that names it with no UID beside it. A folder moves
## whole. A delete moves the file or folder, with its companions, to the
## system's trash, as the dock does, and answers the scenes and resources
## that now point at nothing (their dependencies, by path or UID) and the
## files whose text still names it. Neither is a step of the editor's undo
## history, as a move or delete in the dock is not.

const TOPIC := "file"

const FbUtil := preload("util.gd")
const FbCompat := preload("../editor_compat.gd")
const FbPaths := preload("paths.gd")
const FbPolicy := preload("policy.gd")

## The files read for a path still named in their text.
const TEXT_EXTENSIONS := ["gd", "cs", "tscn", "tres", "gdshader", "gdshaderinc", "godot", "cfg", "json"]
## The resources whose dependencies are read after a delete.
const RESOURCE_EXTENSIONS := ["tscn", "tres", "scn", "res", "material", "anim", "mesh"]
## The most places named in an answer.
const NAMED_MOST := 50
## How long the editor's scan after a change is waited for.
const SCAN_PATIENCE_MSEC := 30000

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()


func _init(_host: EditorPlugin) -> void:
	pass


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"move":
			return await move(params)
		"delete":
			return await delete(params)
	return FbUtil.error("unknown_method", "The editor's file requests are move and delete, not '%s'." % verb)


func move(params: Dictionary) -> Variant:
	var from: Variant = FbPaths.to_project_path(str(params.get("from", "")))
	if FbUtil.is_error(from):
		return from
	var asked_to := str(params.get("to", "")).strip_edges()
	var to: Variant = FbPaths.to_project_path(asked_to)
	if FbUtil.is_error(to):
		return to
	var from_path: String = from
	var is_folder := DirAccess.dir_exists_absolute(from_path)
	if not is_folder and not FileAccess.file_exists(from_path):
		return FbUtil.error("not_found", "There is no file or folder at %s." % from_path)
	# A folder named as the place: the file goes into it, keeping its name.
	var to_path: String = to
	if asked_to.ends_with("/") or (DirAccess.dir_exists_absolute(to_path) and not is_folder):
		to_path = to_path.trim_suffix("/") + "/" + from_path.get_file()
	if to_path == from_path:
		return FbUtil.error("bad_request", "%s is already at %s." % [from_path, to_path])
	if is_folder and (to_path + "/").begins_with(from_path + "/"):
		return FbUtil.error("bad_request", "%s cannot move inside itself (%s)." % [from_path, to_path])
	for path in [from_path, to_path]:
		var refused: Variant = policy.refuse_path(path)
		if refused != null:
			return refused
	if FileAccess.file_exists(to_path) or DirAccess.dir_exists_absolute(to_path):
		return FbUtil.error("exists", "%s already exists, so nothing was moved. Delete it first with flockbay_file_delete, or pick another name." % to_path)
	FbPaths.ensure_parent_dir(to_path)
	var moved := PackedStringArray()
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(from_path), ProjectSettings.globalize_path(to_path))
	if err != OK:
		return FbUtil.error("move_failed", "%s could not be moved to %s (%s). Nothing was moved." % [from_path, to_path, error_string(err)])
	moved.append(from_path)
	if not is_folder:
		for companion in [".import", ".uid"]:
			if FileAccess.file_exists(from_path + companion):
				if DirAccess.rename_absolute(ProjectSettings.globalize_path(from_path + companion), ProjectSettings.globalize_path(to_path + companion)) == OK:
					moved.append(from_path + companion)
	_follow_held_resources(from_path, to_path, is_folder)
	var scanned := await _scan()
	return {
		"from": from_path,
		"to": to_path,
		"folder": is_folder,
		"moved": moved,
		"still_named": _text_naming(from_path, is_folder),
		"scan_landed": scanned,
	}


func delete(params: Dictionary) -> Variant:
	var asked: Variant = FbPaths.to_project_path(str(params.get("path", "")))
	if FbUtil.is_error(asked):
		return asked
	var path: String = asked
	if path == "res://":
		return FbUtil.error("bad_request", "The project's own folder cannot be deleted.")
	var is_folder := DirAccess.dir_exists_absolute(path)
	if not is_folder and not FileAccess.file_exists(path):
		return FbUtil.error("not_found", "There is no file or folder at %s." % path)
	var refused: Variant = policy.refuse_path(path)
	if refused != null:
		return refused
	# The UIDs that pointed at it, read before it goes.
	var gone_uids := PackedStringArray()
	for gone in (_files_under(path) if is_folder else PackedStringArray([path])):
		var id := ResourceLoader.get_resource_uid(gone)
		if id != ResourceUID.INVALID_ID:
			gone_uids.append(ResourceUID.id_to_text(id))
	var trashed := PackedStringArray()
	var err := OS.move_to_trash(ProjectSettings.globalize_path(path))
	if err != OK:
		return FbUtil.error("delete_failed", "%s could not be moved to the trash (%s). Nothing was deleted." % [path, error_string(err)])
	trashed.append(path)
	if not is_folder:
		for companion in [".import", ".uid"]:
			if FileAccess.file_exists(path + companion) and OS.move_to_trash(ProjectSettings.globalize_path(path + companion)) == OK:
				trashed.append(path + companion)
	var scanned := await _scan()
	return {
		"path": path,
		"folder": is_folder,
		"trashed": trashed,
		"broken": _pointing_at(path, is_folder, gone_uids),
		"still_named": _text_naming(path, is_folder),
		"scan_landed": scanned,
	}


## Points every resource the editor holds from the old path at the new one,
## as the dock does, so an open scene that uses it saves the new path.
func _follow_held_resources(from_path: String, to_path: String, is_folder: bool) -> void:
	var pairs := []
	if is_folder:
		for moved in _files_under(to_path):
			pairs.append([from_path + moved.substr(to_path.length()), moved])
	else:
		pairs.append([from_path, to_path])
	for pair in pairs:
		if ResourceLoader.has_cached(pair[0]):
			var held := ResourceLoader.load(pair[0])
			if held != null:
				held.take_over_path(pair[1])
	# A scene open in the editor saves where its root says it came from.
	for root: Node in FbCompat.open_scene_roots():
		for pair in pairs:
			if root.scene_file_path == pair[0]:
				root.scene_file_path = pair[1]


## Has the editor scan the project and waits for it to land, up to
## SCAN_PATIENCE_MSEC. False when it did not.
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


## The places whose text still names the path (or, for a folder, anything
## under it): [{file, line, text}], a scene or resource line that has a UID
## beside the path left out, since the UID is what Godot follows.
func _text_naming(path: String, is_folder: bool) -> Array:
	var wanted := path + "/" if is_folder else path
	var found := []
	for file in _text_files("res://"):
		var lines := FileAccess.get_file_as_string(file).split("\n")
		var resource := file.get_extension() in ["tscn", "tres"]
		for index in lines.size():
			var line: String = lines[index]
			if not _names(line, wanted, is_folder):
				continue
			if resource and line.begins_with("[ext_resource") and line.contains("uid=\"uid://"):
				continue
			found.append({"file": file, "line": index + 1, "text": line.strip_edges().left(160)})
			if found.size() >= NAMED_MOST:
				return found
	return found


## Whether a line names the path: the exact path, ended where a path ends.
static func _names(line: String, wanted: String, is_folder: bool) -> bool:
	var at := line.find(wanted)
	while at >= 0:
		if is_folder:
			return true
		var after := at + wanted.length()
		if after >= line.length():
			return true
		var next := line[after]
		if not (next.is_valid_identifier() or next.is_valid_int() or next in [".", "/", "-", "_"]):
			return true
		at = line.find(wanted, after)
	return false


## The scenes and resources whose dependencies name the deleted path (or
## anything under it) or one of its UIDs: [{file, missing}].
func _pointing_at(path: String, is_folder: bool, gone_uids: PackedStringArray) -> Array:
	var found := []
	for file in _resource_files("res://"):
		for dependency in ResourceLoader.get_dependencies(file):
			var named: String = dependency.get_slice("::", 2) if dependency.contains("::") else dependency
			var uid: String = dependency.get_slice("::", 0) if dependency.contains("::") else ""
			var hit := named == path or (is_folder and named.begins_with(path + "/")) or (not uid.is_empty() and uid in gone_uids)
			if hit:
				found.append({"file": file, "missing": named if not named.is_empty() else uid})
				break
		if found.size() >= NAMED_MOST:
			break
	return found


## The game's text files, Flockbay's own and hidden folders left out.
func _text_files(dir_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	_walk(dir_path, TEXT_EXTENSIONS, out)
	if FileAccess.file_exists("res://project.godot") and not "res://project.godot" in out:
		out.append("res://project.godot")
	return out


func _resource_files(dir_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	_walk(dir_path, RESOURCE_EXTENSIONS, out)
	return out


## Every file under a folder, whatever it is.
func _files_under(dir_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	_walk(dir_path.trim_suffix("/") + "/", [], out)
	return out


func _walk(dir_path: String, extensions: Array, out: PackedStringArray) -> void:
	if dir_path != "res://" and policy.refuse_path(dir_path) != null:
		return
	if FileAccess.file_exists(dir_path + ".gdignore"):
		return
	for file in DirAccess.get_files_at(dir_path):
		if extensions.is_empty() or file.get_extension().to_lower() in extensions:
			if policy.refuse_path(dir_path + file) == null:
				out.append(dir_path + file)
	for sub in DirAccess.get_directories_at(dir_path):
		if not sub.begins_with("."):
			_walk(dir_path + sub + "/", extensions, out)
