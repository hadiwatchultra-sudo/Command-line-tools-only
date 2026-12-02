@tool
extends RefCounted
## Reads the game's project for an agent: `editor.project.info` (name, main
## scene, renderer, window, the physics engines and tick rate, autoloads, input
## actions, named layers, classes declared with class_name, plugins), `.files` (files as Godot sees them, with
## their resource types) and `.settings` (settings by name or prefix).
##
## Settings are read from project.godot on disk with a fresh ConfigFile on
## every request, never from the editor's ProjectSettings: the app writes that
## file while the editor runs (its own autoloads on every Play, and every
## change an agent asks for), and the file is what the game runs from. Nothing
## here writes project settings. A change is the app's
## (`app.set_project_settings`, `app.set_input_action`), made with Godot's own
## serializer in a headless run of its own. The editor's copy follows the file
## (`project_file.gd` in the host plugin), so the editor's own Project Settings
## shows the change and a save of project settings later keeps it.
##
## A physics engine setting the file leaves to Godot reads DEFAULT, which
## names no engine, so `info` and `settings` say what it comes to: the engine
## the file names when this Godot has it, and otherwise the class of Godot's
## default server (`_physics_engine`).
##
## Classes reached by name are Godot 4.7.2's.

const TOPIC := "project"
## The verbs that change nothing before their last wait: a request for one
## that Godot cancelled is asked again (`agent.gd`).
const ASK_AGAIN := ["files"]

const FbUtil := preload("util.gd")
const FbCompat := preload("../editor_compat.gd")
const FbPaths := preload("paths.gd")
const FbCodec := preload("codec.gd")

const FILE_LIMIT := 1000
## The most folders a refusal for a folder the game does not have names.
const FOLDERS_NAMED_MOST := 40
## Where a Play keeps the recordings of a person's play.
const RECORDINGS_FOLDER := "res://.flockbay/recordings"
const SETTINGS_LIMIT := 300
const SCAN_WAIT_MSEC := 15000
## The settings that pick a physics engine, each with the singleton its server
## is reached by.
const PHYSICS_ENGINES := {
	"physics/3d/physics_engine": "PhysicsServer3D",
	"physics/2d/physics_engine": "PhysicsServer2D",
}
## Where the class of Godot's default server for each of those settings is
## kept, on Engine, for the life of the editor's process.
const DEFAULT_SERVERS_META := "flockbay_default_physics_servers"
const MOUSE_BUTTON_NAMES := {
	MOUSE_BUTTON_LEFT: "Left", MOUSE_BUTTON_RIGHT: "Right", MOUSE_BUTTON_MIDDLE: "Middle",
	MOUSE_BUTTON_WHEEL_UP: "Wheel Up", MOUSE_BUTTON_WHEEL_DOWN: "Wheel Down",
	MOUSE_BUTTON_WHEEL_LEFT: "Wheel Left", MOUSE_BUTTON_WHEEL_RIGHT: "Wheel Right",
	MOUSE_BUTTON_XBUTTON1: "Back", MOUSE_BUTTON_XBUTTON2: "Forward",
}

var _host: EditorPlugin


func _init(host: EditorPlugin) -> void:
	_host = host
	note_default_servers()


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"info":
			return info(params)
		"files":
			return await files(params)
		"settings":
			return settings(params)
	return FbUtil.error("unknown_method", "The editor has no project request called %s." % verb)


func info(_params: Dictionary) -> Variant:
	var project: Variant = _read_project()
	if FbUtil.is_error(project):
		return project
	var config: ConfigFile = project
	var main_scene := str(_setting(config, "application/run/main_scene"))
	if main_scene.begins_with("uid://"):
		main_scene = FbCompat.uid_path(main_scene)
	var autoloads := []
	for name in _keys(config, "autoload"):
		var value := str(config.get_value("autoload", name))
		var path := value.trim_prefix("*")
		if path.begins_with("uid://"):
			path = FbCompat.uid_path(path)
		autoloads.append({"name": name, "path": path, "global": value.begins_with("*")})
	var actions := []
	for name in _keys(config, "input"):
		actions.append(_action(name, config.get_value("input", name)))
	var layers := {}
	for name in _keys(config, "layer_names"):
		var label := str(config.get_value("layer_names", name))
		if label != "":
			layers[name] = label
	var classes := []
	for entry in ProjectSettings.get_global_class_list():
		classes.append({"class": entry["class"], "extends": entry["base"], "path": entry["path"]})
	return {
		"name": str(_setting(config, "application/config/name")),
		"path": ProjectSettings.globalize_path("res://"),
		"main_scene": main_scene,
		"features": _list(_setting(config, "application/config/features")),
		"renderer": str(_setting(config, "rendering/renderer/rendering_method")),
		"physics": {
			"ticks_per_second": _setting(config, "physics/common/physics_ticks_per_second"),
			"engine_3d": _physics_engine(config, "physics/3d/physics_engine"),
			"engine_2d": _physics_engine(config, "physics/2d/physics_engine"),
		},
		"window": {
			"width": _setting(config, "display/window/size/viewport_width"),
			"height": _setting(config, "display/window/size/viewport_height"),
			"stretch_mode": str(_setting(config, "display/window/stretch/mode")),
		},
		"autoloads": autoloads,
		"input_actions": actions,
		"layer_names": layers,
		"global_classes": classes,
		"plugins": _list(_setting(config, "editor_plugins/enabled")),
	}


func files(params: Dictionary) -> Variant:
	var start := str(params.get("dir", "res://"))
	var dir_path: Variant = FbPaths.to_project_path(start) if start not in ["", "res://"] else "res://"
	if FbUtil.is_error(dir_path):
		return dir_path
	var filesystem := EditorInterface.get_resource_filesystem()
	# Pick up files added or changed outside Godot since the editor last looked.
	var scanned: bool = await _scan(filesystem)
	var extensions := PackedStringArray()
	for extension in params.get("extensions", []):
		extensions.append(str(extension).trim_prefix(".").to_lower())
	var type_filter := str(params.get("type", ""))
	var include_addons := bool(params.get("include_addons", false)) or str(dir_path).begins_with("res://addons")
	var out := []
	var state := {"more": 0}
	var directory := filesystem.get_filesystem_path(dir_path)
	if directory == null:
		if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir_path)):
			return no_folder(str(dir_path))
		# On disk but not in the editor's tree: its scan has not reached the
		# folder yet, or the folder is under a .gdignore. Its files are listed
		# as they are on disk, without the resource types only an import gives.
		_collect_on_disk(str(dir_path), extensions, include_addons, out, state)
		return {"dir": dir_path, "files": out, "more": state["more"], "scanning": not scanned,
			"unscanned": true, "recordings": _recordings()}
	_collect(directory, extensions, type_filter, include_addons, out, state)
	return {"dir": dir_path, "files": out, "more": state["more"], "scanning": not scanned, "recordings": _recordings()}


## Why a listing of `dir_path` has nothing to list: it is a file, or the game
## has no such folder. The second names the folders in the nearest folder
## above it that exists, so the next ask names one that is there. The app
## says the same with no editor open.
static func no_folder(dir_path: String) -> Dictionary:
	if FileAccess.file_exists(dir_path):
		return FbUtil.error("not_a_folder", "%s is a file, not a folder. flockbay_script_read reads a text file, and dir %s lists the folder it is in." % [dir_path, dir_path.get_base_dir()])
	var above := dir_path.get_base_dir()
	while above != "res://" and not DirAccess.dir_exists_absolute(above):
		above = above.get_base_dir()
	var folders := PackedStringArray()
	for folder in DirAccess.get_directories_at(above):
		if not folder.begins_with("."):
			folders.append(folder)
	folders.sort()
	if folders.is_empty():
		return FbUtil.error("not_found", "The game has no folder %s, and %s holds no folders. Leave dir out to list the whole game." % [dir_path, above])
	var named := PackedStringArray()
	for folder in folders.slice(0, FOLDERS_NAMED_MOST):
		named.append(above.path_join(folder))
	var more := " and %d more" % (folders.size() - FOLDERS_NAMED_MOST) if folders.size() > FOLDERS_NAMED_MOST else ""
	return FbUtil.error("not_found", "The game has no folder %s. The folders in %s are %s%s. Pass one of those, or leave dir out to list the whole game." % [dir_path, above, ", ".join(named), more])


## A folder's files as they are on disk, for one the editor's tree does not
## hold: each with the type "file", since only Godot's import knows the rest.
## Hidden entries (".godot", ".import" caches) are skipped, as the editor skips them.
func _collect_on_disk(dir_path: String, extensions: PackedStringArray, include_addons: bool,
		out: Array, state: Dictionary) -> void:
	if not include_addons and dir_path.begins_with("res://addons/"):
		return
	var absolute := ProjectSettings.globalize_path(dir_path)
	for file in DirAccess.get_files_at(absolute):
		if file.begins_with(".") or file.get_extension() == "import":
			continue
		if not extensions.is_empty() and not file.get_extension().to_lower() in extensions:
			continue
		if out.size() >= FILE_LIMIT:
			state["more"] += 1
			continue
		out.append({"path": dir_path.path_join(file), "type": "file"})
	for folder in DirAccess.get_directories_at(absolute):
		if not folder.begins_with("."):
			_collect_on_disk(dir_path.path_join(folder), extensions, include_addons, out, state)


## The recordings a Play kept of a person's play, by name, which a Play, a
## headless run or a capture replays. They live in the app's own folder, which
## the editor does not scan, so they are read from disk.
static func _recordings() -> PackedStringArray:
	var names := PackedStringArray()
	if not DirAccess.dir_exists_absolute(RECORDINGS_FOLDER):
		return names
	for file in DirAccess.get_files_at(RECORDINGS_FOLDER):
		if file.get_extension() == "json":
			names.append(file.get_basename())
	names.sort()
	return names


## Has the editor scan the game's folders, and returns true once that scan's
## tree is the one `get_filesystem_path` reads, or false when it has not got
## there within SCAN_WAIT_MSEC. The scan is one started here, never one that
## was already running, which may have read the folders before a file this
## request is after was written. `is_scanning()` turns false on the scan
## thread, before the editor puts the new tree in place, and `scan()` does
## nothing while a scan runs or one that ended is not yet joined. The editor
## emits `sources_changed` at the end of every scan, full or changes-only,
## once the new tree is in place and its imports have run.
func _scan(filesystem: EditorFileSystem) -> bool:
	var deadline := Time.get_ticks_msec() + SCAN_WAIT_MSEC
	# Its own scan, never one started inside another request's.
	var turn: RefCounted = await FbUtil.scan_turn(_host.get_tree(), deadline)
	if turn == null:
		return false
	var landed := {"scans": 0}
	var count_landed := func(_sources_exist: bool) -> void: landed["scans"] += 1
	filesystem.sources_changed.connect(count_landed)
	var started := false
	while true:
		if not started and not filesystem.is_scanning():
			landed["scans"] = 0
			filesystem.scan()
			# A scan that runs without a thread has landed by the time scan() returns.
			started = filesystem.is_scanning() or landed["scans"] > 0
		if (started and landed["scans"] > 0) or Time.get_ticks_msec() >= deadline:
			break
		await _host.get_tree().process_frame
	filesystem.sources_changed.disconnect(count_landed)
	return started and landed["scans"] > 0


func _collect(directory: EditorFileSystemDirectory, extensions: PackedStringArray, type_filter: String,
		include_addons: bool, out: Array, state: Dictionary) -> void:
	var dir_path := directory.get_path()
	if not include_addons and dir_path.begins_with("res://addons/"):
		return
	for i in directory.get_file_count():
		var path := directory.get_file_path(i)
		if not extensions.is_empty() and not path.get_extension().to_lower() in extensions:
			continue
		var type := str(directory.get_file_type(i))
		if type_filter != "" and not (type == type_filter or (ClassDB.class_exists(type) and ClassDB.class_exists(type_filter) and ClassDB.is_parent_class(type, type_filter))):
			continue
		if out.size() >= FILE_LIMIT:
			state["more"] += 1
			continue
		var entry := {"path": path, "type": type}
		var script_class := str(directory.get_file_script_class_name(i))
		if script_class != "":
			entry["class"] = script_class
		out.append(entry)
	for i in directory.get_subdir_count():
		_collect(directory.get_subdir(i), extensions, type_filter, include_addons, out, state)


## `{settings, defaults?, physics_engines?, truncated?}`. By name, a setting
## project.godot does not name is Godot's default for it, and is listed in
## `defaults`; one Godot does not know either is null; and a physics engine
## setting also answers what it comes to, in `physics_engines`. By prefix, only
## what project.godot names.
func settings(params: Dictionary) -> Variant:
	var project: Variant = _read_project()
	if FbUtil.is_error(project):
		return project
	var config: ConfigFile = project
	var values := {}
	var keys: Variant = params.get("keys", [])
	if keys is Array and not (keys as Array).is_empty():
		var defaults := []
		var engines := {}
		for key in keys:
			var name := str(key)
			var at := _split(name)
			if PHYSICS_ENGINES.has(name):
				engines[name] = _physics_engine(config, name)
			if config.has_section_key(at[0], at[1]):
				values[name] = _to_json(name, config.get_value(at[0], at[1]))
				continue
			var default: Variant = ProjectSettings.property_get_revert(name)
			values[name] = _to_json(name, default)
			if default != null:
				defaults.append(name)
		return {"settings": values, "defaults": defaults, "physics_engines": engines}
	var prefix := str(params.get("prefix", ""))
	if prefix == "":
		return FbUtil.error("bad_request", "Pass keys (a list of setting names) or prefix (such as \"display/window/\").")
	var count := 0
	for section in config.get_sections():
		for key in config.get_section_keys(section):
			var name: String = key if section == "" else section + "/" + key
			if not name.begins_with(prefix):
				continue
			count += 1
			if count > SETTINGS_LIMIT:
				break
			values[name] = _to_json(name, config.get_value(section, key))
	return {"settings": values, "truncated": count > SETTINGS_LIMIT}


## What a physics engine setting comes to for the game, from project.godot as
## it is on disk: `{engines, engine}` when the file names an engine this Godot
## has, which the game then runs on, and otherwise `{engines, default_server,
## unknown?}`. Godot gives a setting that names none of its engines the default
## server: `default_server` is that server's class, or "" when this editor
## cannot tell (`note_default_servers`), and `unknown` is the name the file
## gives when it is not the setting's own default. `engines` are the names the
## setting takes.
func _physics_engine(config: ConfigFile, setting: String) -> Dictionary:
	var engines := _engine_names(setting)
	var value := str(_setting(config, setting))
	if value in engines:
		return {"engines": engines, "engine": value}
	var noted: Dictionary = Engine.get_meta(DEFAULT_SERVERS_META, {})
	var answer := {"engines": engines, "default_server": str(noted.get(setting, ""))}
	if value != str(ProjectSettings.property_get_revert(setting)):
		answer["unknown"] = value
	return answer


## The engines a physics engine setting takes by name: the options Godot lists
## for it, which are the servers registered in this process, without the
## setting's own default, which names none of them.
static func _engine_names(setting: String) -> PackedStringArray:
	var names := PackedStringArray()
	var unset := str(ProjectSettings.property_get_revert(setting))
	for property in ProjectSettings.get_property_list():
		if str(property["name"]) != setting:
			continue
		for option in str(property["hint_string"]).split(",", false):
			if option != unset:
				names.append(option)
		break
	return names


## Notes, once for the life of the editor's process, the class of Godot's
## default server for each physics engine setting. The editor creates its
## servers from project.godot as it starts: a setting that named none of the
## engines then got the default server, so the class of the server this editor
## runs is the default's. A setting that named an engine says nothing about
## the default, which is noted as "". Kept on Engine, which outlives a reload
## of this plugin: by then the editor's copy of the settings follows the file
## and no longer says what the editor started on. The host plugin calls it as
## it starts, before it first copies the file into the editor's settings.
static func note_default_servers() -> void:
	if Engine.has_meta(DEFAULT_SERVERS_META):
		return
	var noted := {}
	for setting in PHYSICS_ENGINES:
		var started_on := str(ProjectSettings.get_setting(setting, ""))
		noted[setting] = "" if started_on in _engine_names(setting) else _server_class(PHYSICS_ENGINES[setting])
	Engine.set_meta(DEFAULT_SERVERS_META, noted)


## The class of the server this process runs behind an engine singleton such
## as PhysicsServer3D, or "" when it cannot be told. A server a GDExtension
## provides reports its own class. A built-in one sits behind a wrapper that
## reports the singleton's class, and Godot registers a built-in server's class
## when it creates one: so it is the one class registered under the
## singleton's that is not an extension's.
static func _server_class(singleton: String) -> String:
	var own := Engine.get_singleton(singleton).get_class()
	if own != singleton:
		return own
	var extension_base := singleton + "Extension"
	var built_in := PackedStringArray()
	for name in ClassDB.get_inheriters_from_class(singleton):
		if name != extension_base and not ClassDB.is_parent_class(name, extension_base):
			built_in.append(name)
	return built_in[0] if built_in.size() == 1 else ""


## project.godot as it is on disk now.
func _read_project() -> Variant:
	var config := ConfigFile.new()
	var loaded := config.load("res://project.godot")
	if loaded != OK:
		return FbUtil.error("project_unreadable", "project.godot could not be read (%s)." % error_string(loaded))
	return config


## What project.godot says for `name`, or Godot's default when it says nothing.
func _setting(config: ConfigFile, name: String) -> Variant:
	var at := _split(name)
	if config.has_section_key(at[0], at[1]):
		return config.get_value(at[0], at[1])
	return ProjectSettings.property_get_revert(name)


static func _list(value: Variant) -> Array:
	return Array(value) if value is PackedStringArray or value is Array else []


func _keys(config: ConfigFile, section: String) -> PackedStringArray:
	return config.get_section_keys(section) if config.has_section(section) else PackedStringArray()


## A setting's section and key in project.godot, as Godot writes them: the
## first part of the name is the section, and a name without one is in the
## file's global section.
static func _split(name: String) -> PackedStringArray:
	var slash := name.find("/")
	if slash < 0:
		return PackedStringArray(["", name])
	return PackedStringArray([name.substr(0, slash), name.substr(slash + 1)])


func _to_json(name: String, value: Variant) -> Variant:
	if name.begins_with("input/") and value is Dictionary:
		return _action(name.trim_prefix("input/"), value)
	return FbCodec.to_json(value)


func _action(name: String, value: Variant) -> Dictionary:
	var events := PackedStringArray()
	var deadzone: Variant = null
	if value is Dictionary:
		deadzone = value.get("deadzone")
		for event in value.get("events", []):
			events.append(describe_input(event))
	return {"name": name, "events": events, "deadzone": deadzone}


## An input event in the words `flockbay_set_input_action` reads back. A
## joypad button also carries Godot's own name for it.
static func describe_input(event: Variant) -> String:
	if event is InputEventKey:
		var key: InputEventKey = event
		var code := key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
		if code == KEY_NONE:
			code = key.key_label
		var parts := PackedStringArray()
		if key.ctrl_pressed:
			parts.append("Ctrl")
		if key.shift_pressed:
			parts.append("Shift")
		if key.alt_pressed:
			parts.append("Alt")
		if key.meta_pressed:
			parts.append("Meta")
		parts.append(OS.get_keycode_string(code))
		return "+".join(parts)
	if event is InputEventMouseButton:
		var index := (event as InputEventMouseButton).button_index
		return "Mouse " + str(MOUSE_BUTTON_NAMES.get(index, "Button %d" % index))
	if event is InputEventJoypadButton:
		var text := (event as InputEventJoypadButton).as_text()
		var named := text.substr(text.find("(")) if text.contains("(") else ""
		return ("Joypad Button %d %s" % [(event as InputEventJoypadButton).button_index, named]).strip_edges()
	if event is InputEventJoypadMotion:
		var motion: InputEventJoypadMotion = event
		return "Joypad Axis %d%s" % [motion.axis, "+" if motion.axis_value > 0 else "-"]
	if event is InputEvent:
		return (event as InputEvent).as_text()
	return str(event)
