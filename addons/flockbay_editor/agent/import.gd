@tool
extends RefCounted
## An asset's import settings, as Godot's Import dock reads and changes them:
## `editor.import.read {path}` answers the importer, the resource type it
## makes and every option in the asset's `.import` file (Godot writes each one
## there); `editor.import.set {path, options}` writes the options given and
## reimports that asset through the editor's filesystem, as the dock's
## Reimport does, answering each option's value before and after and every
## error the importer reported. `editor.import.reimport {paths?}` has Godot
## import again: the editor scans the game's files, which imports whatever is
## new or changed on disk, and each asset named that the scan did not import
## is then imported from its file and its `.import` as they are, changed or
## not, as the dock's Reimport does.
##
## A value is converted to the type the option already has in the file, the
## way a property is (`codec.gd`): an enum option is its number. An option the
## importer does not have is refused with the ones it has, since the importer
## would ignore it. Flockbay's own files are refused (`policy.gd`). A changed
## import is not a step of the editor's undo history, as the dock's is not.

const TOPIC := "import"
## The verbs that change nothing before their last wait: a request for one
## that Godot cancelled is asked again (`agent.gd`).
const ASK_AGAIN := ["read", "reimport"]

const FbUtil := preload("util.gd")
const FbPaths := preload("paths.gd")
const FbPolicy := preload("policy.gd")
const FbCodec := preload("codec.gd")
## Extends Godot 4.5's Logger: made through FbCompat.new_capture.
const ERROR_CAPTURE := "res://addons/flockbay_editor/agent/error_capture.gd"
const FbCompat := preload("../editor_compat.gd")

## How long the editor's scan is waited for when an asset has no `.import`
## yet, as one just written to the folder has not.
const SCAN_PATIENCE_MSEC := 30000
## How long a reimport waits for the scan it starts to land, imports
## included, before it answers without it.
const REIMPORT_PATIENCE_MSEC := 240000
## At most this many of the assets a scan imported are named in an answer.
const IMPORTED_NAMED_MOST := 60
## Where the editor's progress bar reports from. It complains when one import
## starts inside another, as a model's extracted textures do when Godot finds
## them used in 3D and imports them again; that is about the bar, never an
## asset, so it is left out of what the importer reported.
const PROGRESS_BAR_SOURCE := "editor/gui/progress_dialog.cpp"

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()


func _init(_host: EditorPlugin) -> void:
	pass


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"read":
			return await read(params)
		"set":
			return await change(params)
		"reimport":
			return await reimport(params)
	return FbUtil.error("unknown_method", "The editor's import requests are read, set and reimport, not '%s'." % verb)


func read(params: Dictionary) -> Variant:
	var settings: Variant = await _settings(str(params.get("path", "")))
	if FbUtil.is_error(settings):
		return settings
	return _answer(settings)


func change(params: Dictionary) -> Variant:
	var settings: Variant = await _settings(str(params.get("path", "")))
	if FbUtil.is_error(settings):
		return settings
	var path: String = settings["path"]
	var refused: Variant = policy.refuse_path(path)
	if refused != null:
		return refused
	var asked: Variant = params.get("options")
	if not asked is Dictionary or (asked as Dictionary).is_empty():
		return FbUtil.error("bad_request", "options is an object of import options and their values, such as {\"compress/mode\": 2}.")
	var config: ConfigFile = settings["config"]
	var known := config.get_section_keys("params") if config.has_section("params") else PackedStringArray()
	var unknown := PackedStringArray()
	for key in asked:
		if not str(key) in known:
			unknown.append(str(key))
	if not unknown.is_empty():
		return FbUtil.error("unknown_option", "The %s importer has no option %s for %s, so nothing was changed.%s Its options: %s." % [
			settings["importer"], ", ".join(unknown), path, FbCodec.suggest(unknown[0], known), ", ".join(known)])
	var before := {}
	for key in asked:
		var name := str(key)
		var had: Variant = config.get_value("params", name)
		var value: Variant = FbCodec.from_json(asked[key], {"type": typeof(had), "name": name})
		if FbUtil.is_error(value):
			return value
		before[name] = had
		config.set_value("params", name, value)
	if not await _import_settled(SCAN_PATIENCE_MSEC):
		return FbUtil.error("editor_importing", "The editor is still importing, so nothing was changed. Ask again once its import finishes.")
	var import_path: String = settings["import_path"]
	var saved := config.save(import_path)
	if saved != OK:
		return FbUtil.error("write_failed", "Writing %s failed (error %d), so nothing was reimported." % [import_path, saved])

	var capture: Object = FbCompat.new_capture(ERROR_CAPTURE)
	FbCompat.listen(capture)
	EditorInterface.get_resource_filesystem().reimport_files(PackedStringArray([path]))
	FbCompat.stop_listening(capture)
	var after: Variant = await _settings(path)
	if FbUtil.is_error(after):
		return after
	var answer := _answer(after)
	var changed := {}
	for name: String in before:
		changed[name] = {
			"before": FbCodec.to_json(before[name]),
			"after": FbCodec.to_json((after["config"] as ConfigFile).get_value("params", name)),
		}
	answer["set"] = changed
	answer["errors"] = capture.take()
	return answer


## Has Godot import assets again and answers once the import is done:
## `{imported: [{path, importer, type, by}], more, not_imported, scan_landed,
## errors}`. `by` is "scan" for an asset the editor's scan found new or
## changed, and "asked" for one imported because it was named. An asset with
## no importer (a script, a scene saved by Godot) is in `not_imported`.
##
## The scan comes first, and the named assets are imported only once it has
## landed: `reimport_files` inside another import is not something the
## editor allows for. A scan that has not landed in REIMPORT_PATIENCE_MSEC, or
## an import still running SCAN_PATIENCE_MSEC after it, is said (`scan_landed`
## false) and nothing is forced.
func reimport(params: Dictionary) -> Variant:
	var refused: Variant = policy.refuse_before_arrival()
	if refused != null:
		return refused
	var given: Variant = params.get("paths", [])
	if not given is Array:
		return FbUtil.error("bad_request", "paths is a list of res:// paths, such as [\"res://models/hero.glb\"]. Leave it out to import whatever is new or changed.")
	var asked := PackedStringArray()
	for item in given:
		var named: Variant = FbPaths.to_project_path(str(item))
		if FbUtil.is_error(named):
			return named
		var path: String = named
		if path.get_extension() == "import":
			path = path.get_basename()
		if not FileAccess.file_exists(path):
			return FbUtil.error("not_found", "There is no file at %s. Nothing was imported." % path)
		refused = policy.refuse_path(path)
		if refused != null:
			return refused
		if not path in asked:
			asked.append(path)

	var filesystem := EditorInterface.get_resource_filesystem()
	# An Array, so what the signal appends is seen here.
	var seen := []
	var on_imported := func(files: PackedStringArray) -> void: seen.append_array(files)
	var capture: Object = FbCompat.new_capture(ERROR_CAPTURE)
	FbCompat.listen(capture)
	filesystem.resources_reimported.connect(on_imported)
	var landed: bool = await _scan_landed()
	# The scan's own imports, or another request's, end before any is forced.
	if landed:
		landed = await _import_settled(SCAN_PATIENCE_MSEC)
	var by_scan := seen.duplicate()
	var forced := PackedStringArray()
	var not_imported := PackedStringArray()
	if landed:
		for path in asked:
			if path in by_scan:
				continue
			if FileAccess.file_exists(path + ".import"):
				forced.append(path)
			else:
				not_imported.append(path)
		if not forced.is_empty():
			filesystem.reimport_files(forced)
	filesystem.resources_reimported.disconnect(on_imported)
	FbCompat.stop_listening(capture)

	var imported := []
	var more := 0
	for path: String in by_scan:
		if imported.size() >= IMPORTED_NAMED_MOST and not path in asked:
			more += 1
			continue
		imported.append(_imported(path, "scan"))
	for path in forced:
		imported.append(_imported(path, "asked"))
	var errors := []
	for entry in capture.take():
		if str(entry.get("file", "")) != PROGRESS_BAR_SOURCE:
			errors.append(entry)
	return {
		"imported": imported,
		"more": more,
		"not_imported": not_imported,
		"scan_landed": landed,
		"errors": errors,
	}


## One imported asset as the answer names it: its importer and the resource
## it makes, read from its `.import`.
func _imported(path: String, by: String) -> Dictionary:
	var config := ConfigFile.new()
	var read := config.load(path + ".import") == OK
	return {
		"path": path,
		"importer": str(config.get_value("remap", "importer", "")) if read else "",
		"type": str(config.get_value("remap", "type", "")) if read else "",
		"by": by,
	}


## Starts a scan of the game's files and waits until it has landed:
## `sources_changed`, which the editor emits at the end of every scan once it
## has applied what it found and run the imports. A scan already running may
## have listed the folders before a file was written, so it is let land first
## and this one starts after it. False when no scan of its own landed within
## REIMPORT_PATIENCE_MSEC.
## Waits, for at most `patience_msec`, until the editor is neither scanning
## nor importing, and answers whether it got there. Godot refuses
## `reimport_files` called while an import runs and then ends the editor on a
## fatal error, so nothing here forces an import before this answers true.
func _import_settled(patience_msec: int) -> bool:
	var filesystem := EditorInterface.get_resource_filesystem()
	var tree := Engine.get_main_loop() as SceneTree
	var deadline := Time.get_ticks_msec() + patience_msec
	while filesystem.is_scanning() or FbCompat.is_importing(filesystem):
		if Time.get_ticks_msec() >= deadline:
			return false
		await tree.process_frame
	return true


func _scan_landed() -> bool:
	var filesystem := EditorInterface.get_resource_filesystem()
	var tree := Engine.get_main_loop() as SceneTree
	var deadline := Time.get_ticks_msec() + REIMPORT_PATIENCE_MSEC
	# Its own scan, never one started inside another request's.
	var turn: RefCounted = await FbUtil.scan_turn(tree, deadline)
	if turn == null:
		return false
	var lands := {"count": 0}
	var on_landed := func(_sources_exist: bool) -> void: lands["count"] += 1
	filesystem.sources_changed.connect(on_landed)
	var landed := false
	# A scan asked for while an import runs reimports inside it, which the
	# editor answers with a fatal error: the import ends first.
	while (filesystem.is_scanning() or FbCompat.is_importing(filesystem)) and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	while Time.get_ticks_msec() < deadline:
		if FbCompat.is_importing(filesystem):
			await tree.process_frame
			continue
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


## The asset's path and its `.import` read: {path, import_path, config,
## importer, type}, or a failure.
func _settings(input: String) -> Variant:
	var asked: Variant = FbPaths.to_project_path(input)
	if FbUtil.is_error(asked):
		return asked
	var path: String = asked
	if path.get_extension() == "import":
		path = path.get_basename()
	if not FileAccess.file_exists(path):
		return FbUtil.error("not_found", "There is no file at %s." % path)
	var import_path := path + ".import"
	if not FileAccess.file_exists(import_path):
		await _scan()
	if not FileAccess.file_exists(import_path):
		return FbUtil.error("not_imported", "%s has no import settings: Godot imports images, 3D scenes, audio and fonts and keeps their settings in a .import file beside them. A script, a scene or a resource it saves itself has none." % path)
	var config := ConfigFile.new()
	var err := config.load(import_path)
	if err != OK:
		return FbUtil.error("read_failed", "Godot could not read %s (error %d)." % [import_path, err])
	return {
		"path": path,
		"import_path": import_path,
		"config": config,
		"importer": str(config.get_value("remap", "importer", "")),
		"type": str(config.get_value("remap", "type", "")),
	}


func _answer(settings: Dictionary) -> Dictionary:
	var config: ConfigFile = settings["config"]
	var options := {}
	if config.has_section("params"):
		for key in config.get_section_keys("params"):
			options[key] = FbCodec.to_json(config.get_value("params", key))
	return {
		"path": settings["path"],
		"import_file": settings["import_path"],
		"importer": settings["importer"],
		"type": settings["type"],
		"options": options,
	}


func _scan() -> void:
	var filesystem := EditorInterface.get_resource_filesystem()
	var tree := Engine.get_main_loop() as SceneTree
	var deadline := Time.get_ticks_msec() + SCAN_PATIENCE_MSEC
	# Its own scan, never one started inside another request's.
	var turn: RefCounted = await FbUtil.scan_turn(tree, deadline)
	if turn == null:
		return
	var lands := {"count": 0}
	var on_landed := func() -> void: lands["count"] += 1
	filesystem.filesystem_changed.connect(on_landed)
	while filesystem.is_scanning() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	filesystem.scan()
	while lands["count"] == 0 and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	filesystem.filesystem_changed.disconnect(on_landed)
