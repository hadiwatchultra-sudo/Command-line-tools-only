@tool
extends RefCounted
## What the chat asks of the editor, answered the same wherever the chat is: in
## the dock (chat_dock.gd) or in Flockbay's window with no dock to hold it
## (chat_away.gd). Needs nothing of the dock, so it loads on every editor.

const FB_TEXT := preload("text.gd")
## Where the host plugin keeps itself on Engine (plugin.gd `HOST_META`).
const HOST_META := "flockbay_editor_host"

## The keys the page hands the editor while the chat has the keyboard: F5 and
## F6 are Play, F8 is Stop, Ctrl+S saves the scene and Ctrl+Shift+P opens the
## command palette, as in the rest of the editor. Pressed and released in the
## editor's own window, so they reach whatever answers them there, the
## developer's own shortcuts included.
const EDITOR_KEYS := {"F5": KEY_F5, "F6": KEY_F6, "F8": KEY_F8, "S": KEY_S, "P": KEY_P}
## Keys whose next step is typing in the editor (the palette's search field):
## the editor takes the keyboard before they are pressed.
const KEYS_THAT_TYPE_IN_THE_EDITOR := ["P"]


## Whether `key` (the page's `editorKey`) is one the editor takes the keyboard
## for before it is pressed.
static func types_in_the_editor(key: Dictionary) -> bool:
	return str(key.get("key", "")) in KEYS_THAT_TYPE_IN_THE_EDITOR


## Presses and releases `key` (the page's `editorKey`) in the editor; a key not
## in EDITOR_KEYS is not pressed.
static func press_editor_key(key: Dictionary) -> void:
	var keycode: int = EDITOR_KEYS.get(str(key.get("key", "")), KEY_NONE)
	if keycode == KEY_NONE:
		return
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.pressed = pressed
		event.ctrl_pressed = bool(key.get("ctrl", false))
		event.shift_pressed = bool(key.get("shift", false))
		event.alt_pressed = bool(key.get("alt", false))
		Input.parse_input_event(event)


## A res:// path the chat names, opened where the editor shows it: a script at
## its line in the Script editor, a scene on its own screen, anything else
## selected in FileSystem and shown in the Inspector. Only a file or folder in
## this project opens; any other path opens nothing. A view without the Script
## editor (Minimal) says where scripts open instead.
static func open_in_editor(ask: Dictionary) -> void:
	var asked: Variant = ask.get("path")
	if not (asked is String):
		return
	var path := asked as String
	if not path.begins_with("res://") or path.contains(".."):
		return
	if not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path):
		return
	var asked_line: Variant = ask.get("line")
	var line := int(asked_line) if (asked_line is float or asked_line is int) and int(asked_line) > 0 else -1
	var extension := path.get_extension().to_lower()
	if extension == "tscn" or extension == "scn":
		EditorInterface.open_scene_from_path(path)
		return
	var resource: Resource = load(path) if ResourceLoader.exists(path) else null
	if resource is Script:
		var host: Object = Engine.get_meta(HOST_META) if Engine.has_meta(HOST_META) else null
		# Minimal hides the bottom panel and the toaster with it: the Game
		# screen's Output says it.
		if host != null and host.has_method("has_script_editor") and not bool(host.call("has_script_editor")):
			host.call("say_in_output", FB_TEXT.NO_SCRIPT_EDITOR)
			return
		EditorInterface.set_main_screen_editor("Script")
		EditorInterface.edit_script(resource as Script, line, 0)
		return
	EditorInterface.select_file(path)
	if resource != null:
		EditorInterface.edit_resource(resource)
