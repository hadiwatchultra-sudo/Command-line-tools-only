@tool
extends RefCounted
## What the plugin needs from Godot's editor that Godot 4.7 added, answered the
## same way on 4.6. Each one asks for the 4.7 call when the editor has it, and
## on 4.6 reads the same state the way Godot's own editor shows it: a scene
## tab or a script list item marked "(*)" has unsaved changes. Every caller
## guards the developer's unsaved work, so 4.6 is never told "nothing is
## unsaved" for want of a call. And what Godot 4.8 moved: where its own
## screens sit (`editor_screens`). And what is older than 4.6: the editor's
## shortcuts by name (`shortcut`), which a script can reach from 4.6 on.


## Whether this editor hands scripts its shortcuts by name (Godot 4.6 and
## later). An older one keeps them where no script reaches, and keeps none of
## a plugin's.
static func keeps_shortcuts() -> bool:
	return ClassDB.class_has_method(&"EditorSettings", &"get_shortcut")


## The editor's shortcut kept under `name` (`editor/run_project`), or null when
## it keeps none by that name or none a script can reach (before 4.6).
static func shortcut(name: String) -> Shortcut:
	if not keeps_shortcuts():
		return null
	var settings := EditorInterface.get_editor_settings()
	if not bool(settings.call(&"has_shortcut", name)):
		return null
	return settings.call(&"get_shortcut", name) as Shortcut


## Whether `event` is the editor's shortcut kept under `name`. False before
## 4.6, where no shortcut is reached by name.
static func matches_shortcut(name: String, event: InputEvent) -> bool:
	var kept := shortcut(name)
	return kept != null and kept.matches_event(event)


## The control Godot's own 2D, 3D and Script screens sit in. Through 4.7 that
## is `EditorInterface.get_editor_main_screen()`. Godot 4.8 keeps its screens
## in its own main screen and hands plugins a container of their own from that
## call, so there the screens are found by where the 2D editor is.
static func editor_screens() -> Control:
	var screen := EditorInterface.get_editor_main_screen()
	for child in screen.get_children():
		if child.get_class() == "CanvasItemEditor":
			return screen
	for editor in EditorInterface.get_base_control().find_children("*", "CanvasItemEditor", true, false):
		return editor.get_parent() as Control
	return screen


## The open scenes with changes not yet saved, as 4.7's
## `EditorInterface.get_unsaved_scenes()` names them: a scene never saved is
## "". On 4.6 the scene tabs, which list the open scenes in the order
## `get_open_scenes()` names them, mark each unsaved one. Tabs that cannot be
## read leave every open scene counted as unsaved.
static func unsaved_scenes() -> PackedStringArray:
	if EditorInterface.has_method(&"get_unsaved_scenes"):
		return EditorInterface.call(&"get_unsaved_scenes")
	var open := EditorInterface.get_open_scenes()
	if open.is_empty():
		return PackedStringArray()
	var tabs := _scene_tabs()
	if tabs == null or tabs.tab_count != open.size():
		return open
	var unsaved := PackedStringArray()
	for index in tabs.tab_count:
		if tabs.get_tab_title(index).ends_with("(*)"):
			unsaved.append(open[index])
	return unsaved


## The open scripts and text files with changes not yet saved, by path, as
## 4.7's `ScriptEditor.get_unsaved_files()` names them. On 4.6 the script
## list marks each unsaved one, once the editor's idle check after the last
## keystroke has run, and gives its path as the item's tooltip. A list that
## cannot be read leaves every open script counted as unsaved.
static func unsaved_scripts(editor: ScriptEditor) -> PackedStringArray:
	if editor == null:
		return PackedStringArray()
	if editor.has_method(&"get_unsaved_files"):
		return editor.call(&"get_unsaved_files")
	var list := _script_list(editor)
	var unsaved := PackedStringArray()
	if list == null:
		for script: Script in editor.get_open_scripts():
			unsaved.append(script.resource_path)
		return unsaved
	for index in list.item_count:
		if list.get_item_text(index).ends_with("(*)"):
			unsaved.append(list.get_item_tooltip(index))
	return unsaved


## Saves every open script, as the script editor's File › Save All does. On 4.6
## that menu item is pressed: the script editor saves through it.
static func save_all_scripts(editor: ScriptEditor) -> void:
	if editor == null:
		return
	if editor.has_method(&"save_all_scripts"):
		editor.call(&"save_all_scripts")
		return
	for menu: PopupMenu in editor.find_children("*", "PopupMenu", true, false):
		for index in menu.item_count:
			var shortcut := menu.get_item_shortcut(index)
			if menu.get_item_text(index) == "Save All" or (shortcut != null and shortcut.resource_name == "Save All"):
				menu.id_pressed.emit(menu.get_item_id(index))
				return


## Reloads the open scripts whose files changed on disk, asking first about one
## with unsaved changes, as 4.7's `ScriptEditor.reload_open_files()` does. On
## 4.6 the script editor makes the same check when Godot's window gets focus.
static func reload_open_scripts(editor: ScriptEditor) -> void:
	if editor == null:
		return
	if editor.has_method(&"reload_open_files"):
		editor.call(&"reload_open_files")
		return
	editor.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)


## Whether the editor is importing, as 4.7's `EditorFileSystem.is_importing()`
## says. 4.6 says only whether it is scanning, which it imports as part of.
static func is_importing(files: EditorFileSystem) -> bool:
	if files.has_method(&"is_importing"):
		return files.call(&"is_importing")
	return files.is_scanning()


## Moves a menu item to `to`, as 4.7's `PopupMenu.set_item_index()` does. 4.6
## cannot move one, so it stays where it was added.
static func move_menu_item(menu: PopupMenu, from: int, to: int) -> void:
	if menu.has_method(&"set_item_index"):
		menu.call(&"set_item_index", from, to)


# --- What Godot 4.3 to 4.5 lack -------------------------------------------------

## The editor toaster's severities (EditorToaster, from 4.4), by value.
const TOAST_INFO := 0
const TOAST_WARNING := 1
## TYPE_PACKED_VECTOR4_ARRAY (Godot 4.3), by value: an older Godot has no such
## type, so no value is ever of it there.
const TYPE_PACKED_VECTOR4 := 38
## DisplayServer.FEATURE_NATIVE_DIALOG_FILE (4.3), by value; an older Godot
## reports no such feature.
const FEATURE_NATIVE_DIALOG_FILE := 25
## PROPERTY_HINT_DICTIONARY_TYPE, from 4.4. An older Godot never gives it.
const PROPERTY_HINT_DICTIONARY_TYPE := 38
## ClassDB's API types (`class_get_api_type`, from 4.4), by value.
const API_EDITOR := 1
const API_EDITOR_EXTENSION := 3

## The plugin's own undo history (`EditorPlugin.get_undo_redo`), for an editor
## older than 4.4, which has no `EditorInterface.get_editor_undo_redo`.
static var _handed_undo_redo: EditorUndoRedoManager = null
## How many arguments EditorUndoRedoManager.create_action takes: 5 from 4.5
## (`mark_unsaved`), 4 before.
static var _create_action_arity := -1


## A toast in the editor's corner, from 4.4; in Output before it.
static func toast(message: String, severity: int) -> void:
	if EditorInterface.has_method(&"get_editor_toaster"):
		EditorInterface.call(&"get_editor_toaster").push_toast(message, severity)
	else:
		print("flockbay_editor: " + message)


static func hand_undo_redo(manager: EditorUndoRedoManager) -> void:
	_handed_undo_redo = manager


## The editor's undo history: EditorInterface's from 4.4, the plugin's own
## before it (`hand_undo_redo`), which is the same object.
static func undo_redo() -> EditorUndoRedoManager:
	if EditorInterface.has_method(&"get_editor_undo_redo"):
		return EditorInterface.call(&"get_editor_undo_redo") as EditorUndoRedoManager
	return _handed_undo_redo


## `manager.create_action` with what this Godot takes of the arguments: a
## scene worked on from its file (off_screen_changes.gd) takes all five.
static func create_action(manager: Object, action: String, merge_mode: int, context: Object, backward_undo_ops := false, mark_unsaved := true) -> void:
	var arguments := [action, merge_mode, context, backward_undo_ops, mark_unsaved]
	if manager is EditorUndoRedoManager:
		if _create_action_arity < 0:
			_create_action_arity = arguments.size()
			for method in ClassDB.class_get_method_list(&"EditorUndoRedoManager", true):
				if method["name"] == "create_action":
					_create_action_arity = (method["args"] as Array).size()
		arguments = arguments.slice(0, _create_action_arity)
	manager.callv(&"create_action", arguments)


## The roots of every open scene, from 4.5; before it, the one in front.
static func open_scene_roots() -> Array:
	if EditorInterface.has_method(&"get_open_scene_roots"):
		return EditorInterface.call(&"get_open_scene_roots")
	var root := EditorInterface.get_edited_scene_root()
	return [] if root == null else [root]


## A path that may be a `uid://`, as a `res://` path: ResourceUID.ensure_path
## from 4.5, the same lookup before it. A uid this project does not know stays
## as it is.
static func uid_path(path: String) -> String:
	if ResourceUID.has_method(&"ensure_path"):
		return str(ResourceUID.call(&"ensure_path", path))
	if not path.begins_with("uid://"):
		return path
	var id := ResourceUID.text_to_id(path)
	return ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else path


## ClassDB's API type for `name`, from 4.4; -1 before it.
static func class_api_type(name: StringName) -> int:
	if ClassDB.has_method(&"class_get_api_type"):
		return int(ClassDB.call(&"class_get_api_type", name))
	return -1


static func is_editor_class(name: StringName) -> bool:
	return class_api_type(name) in [API_EDITOR, API_EDITOR_EXTENSION]


## A property's setter or getter by name, from 4.4; "" before it.
static func property_setter(name: StringName, property: StringName) -> String:
	return str(ClassDB.call(&"class_get_property_setter", name, property)) if ClassDB.has_method(&"class_get_property_setter") else ""


static func property_getter(name: StringName, property: StringName) -> String:
	return str(ClassDB.call(&"class_get_property_getter", name, property)) if ClassDB.has_method(&"class_get_property_getter") else ""


## The Script editor's breakpoints, from 4.4; none before it.
static func breakpoints(script_editor: ScriptEditor) -> Array:
	if script_editor == null or not script_editor.has_method(&"get_breakpoints"):
		return []
	return Array(script_editor.call(&"get_breakpoints"))


## Godot 4.5's Logger, which the add-on's error captures extend: on an older
## Godot no such script compiles, so none is loaded, and a capture that hears
## nothing stands in (`Silent`). `script_path` is the capture's script.
static func new_capture(script_path: String) -> Object:
	if not ClassDB.class_exists(&"Logger"):
		return Silent.new()
	return (load(script_path) as GDScript).new()


static func listen(capture: Object) -> void:
	if not capture is Silent:
		OS.call(&"add_logger", capture)


static func stop_listening(capture: Object) -> void:
	if not capture is Silent:
		OS.call(&"remove_logger", capture)


## A capture on a Godot without Logger: it hears nothing, with the members the
## add-on's captures have.
class Silent:
	extends RefCounted
	var lines: Array[String] = []
	var dropped_lines := 0
	var errors: Array[Dictionary] = []
	var dropped_errors := 0
	var own_folder := ""
	var lines_most := 0
	var errors_most := 0

	func take() -> Array[Dictionary]:
		return []


static func _scene_tabs() -> TabBar:
	var base := EditorInterface.get_base_control()
	if base == null:
		return null
	for holder in base.find_children("*", "EditorSceneTabs", true, false):
		for bar in holder.find_children("*", "TabBar", true, false):
			return bar as TabBar
	return null


static func _script_list(editor: ScriptEditor) -> ItemList:
	for list in editor.find_children("*", "ItemList", true, false):
		var items := list as ItemList
		for index in items.item_count:
			if items.get_item_tooltip(index).begins_with("res://"):
				return items
	return null


## Script.get_global_name (Godot 4.3); before it, the project's own list of
## global classes.
static func global_name(script: Script) -> String:
	if script.has_method(&"get_global_name"):
		return str(script.call(&"get_global_name"))
	for entry in ProjectSettings.get_global_class_list():
		if str(entry.get("path", "")) == script.resource_path:
			return str(entry.get("class", ""))
	return ""


## ClassDB.class_get_property_default_value (Godot 4.3); null before it.
static func property_default(named: StringName, property: StringName) -> Variant:
	return ClassDB.call(&"class_get_property_default_value", named, property) if ClassDB.has_method(&"class_get_property_default_value") else null


## An EditorFileDialog: Godot 4.2 calls the class abstract to a script, so it
## is made by name.
static func new_editor_file_dialog() -> EditorFileDialog:
	return ClassDB.instantiate(&"EditorFileDialog") as EditorFileDialog


## EditorFileDialog.popup_file_dialog (4.3); a centred popup before it.
static func popup_file_dialog(dialog: EditorFileDialog) -> void:
	if dialog.has_method(&"popup_file_dialog"):
		dialog.call(&"popup_file_dialog")
	else:
		dialog.popup_centered_ratio()


## A new instance of `script`, a script whose native base Godot 4.2 calls
## abstract to a script (EditorExportPlugin, EditorDebuggerPlugin): made through
## the script, which every Godot allows.
static func instance_of(script: GDScript) -> Object:
	return script.new()
