@tool
extends RefCounted
## A Debug menu Synchronize item held off while a game attached to this editor
## can receive a change it was not built from: Synchronize Script Changes
## (`SCRIPTS`) and Synchronize Scene Changes (`SCENES`), one instance each.
##
## With Synchronize Script Changes on, every script the editor saves is sent
## to every game attached to its debugger
## (`ScriptEditor::_live_auto_reload_running_scripts`), and the game reloads
## it under its live instances. On Godot 4.7.2 a reload that adds or changes
## members crashes the game with an access violation on its next frame, and a
## script that does not parse yet stops the game's logic.
##
## The editor saves scripts nobody typed in. Every scene save runs the Script
## editor's Save All (`EditorNode::_save_scene`, `save_editor_external_data`),
## which first applies its on-save formatting to each open script (indentation
## to the project's, trailing whitespace) and then saves the ones that
## changed. A script an agent wrote with spaces, open in the editor, is saved
## by the next scene save and sent to the running game.
##
## With Synchronize Scene Changes on, every step of the editor's undo history
## on the edited scene is sent to every attached game: each property set and
## method called on a node (`EditorDebuggerNode::_properties_changed`,
## `_methods_changed`), nodes added and removed, and the game applies it to
## its own copy of those nodes from its debugger poll (`SceneDebugger`'s live
## edit). An agent's scene changes go through that history
## (agent/scene_edit.gd), so a turn adds, removes and frees nodes under the
## game's running scripts, which hold references to them across frames.
##
## So each item is off:
##
## - while a turn runs;
## - while any attached game is running that a turn ran during, or that saw a
##   script change on disk other than by the editor's own save (an agent over
##   MCP, a shell, another editor). A game started after the change reads the
##   new files from disk and needs none of it.
##
## Games are the editor's debugger sessions, which are exactly the games a
## reload or a live edit reaches. A line to the app that drops keeps the hold
## as it was: the app says again whether a turn runs once the line is back.
##
## The item is turned off through its menu, as Godot's own toggle does,
## because `set_live_auto_reload_running_scripts` and
## `EditorDebuggerNode::set_live_debugging` are not bound for scripts. It is
## turned back on only if this file turned it off, so a developer who turned
## it off keeps it off. The menu keeps its state with the project, so a hold an
## editor did not live to release is released by the next one.
##
## Godot writes the project's editor metadata to disk only when it saves a
## scene or exits, so the file is never read for what holds now: the plugin
## tells the app over its line (`changed`, `pushed`, `withheld`).

const FbDebug := preload("agent/debug.gd")
const FbCompat := preload("editor_compat.gd")

## Each item: the name the editor's settings keep its shortcut under (the
## menu's words are translated), the key set in the project's editor metadata
## while this file holds it off (for the next editor to release a hold this
## one did not), and its name in English for the editor's warnings.
const SCRIPTS := {
	"shortcut": "editor/sync_script_changes",
	"held_key": "script_sync_held",
	"name": "Synchronize Script Changes",
}
const SCENES := {
	"shortcut": "editor/sync_scene_changes",
	"held_key": "scene_sync_held",
	"name": "Synchronize Scene Changes",
}
const HELD_SECTION := "flockbay"

## The item could not be held off: `why` is `shortcut_missing` (the editor has
## no such shortcut), `menu_item_missing` (no checkable menu item carries it)
## or `item_stayed_on` (pressing it left it checked). Emitted once per reason.
signal hold_failed(why: String)
## Whether this file holds the item off, or whether the item is on, changed.
signal changed
## The editor saved a script with Synchronize Script Changes on and a game
## attached: the game is sent that script now.
signal pushed
## A step of the editor's undo history was taken while this file held
## Synchronize Scene Changes off and a game was attached: a change the game
## would have been sent and was not.
signal withheld

## Add to the editor with `add_debugger_plugin`: it hears games start and end.
var games: EditorDebuggerPlugin = FbCompat.instance_of(FbGames)

## Which item this is: `SCRIPTS` or `SCENES`.
var _item: Dictionary
var _held := false
var _turn := false
## An attached game ran during a turn, or saw a script change from outside.
var _game_is_behind := false
var _failed_said: Dictionary = {}
var _said := {}
## The edited scene's undo history and its version as `note_history_step`
## last saw them.
var _history_id_seen := -1
var _history_version_seen := -1


func _init(item: Dictionary = SCRIPTS) -> void:
	_item = item
	games.sessions_changed.connect(_follow)
	var settings := EditorInterface.get_editor_settings()
	if bool(settings.get_project_metadata(HELD_SECTION, _item["held_key"], false)):
		_held = true
		# After the frame the plugin is made in, once the editor's menus are.
		_follow.call_deferred()


## Whether a turn runs on this game, as the app says.
func set_turn(running: bool) -> void:
	_turn = running
	_follow()


## A script changed on disk other than by the editor's own save.
func note_outside_change() -> void:
	if games.any_running():
		_game_is_behind = true
	_follow()


## The editor saved `resource` (EditorPlugin `resource_saved`), which is when
## its Script editor sends a script to the attached games.
func note_saved(resource: Resource) -> void:
	if _item != SCRIPTS:
		return
	var script := resource as Script
	if script == null or script.resource_path.is_empty() or script.resource_path.contains("::"):
		return
	if is_on() and games.any_running():
		pushed.emit()


## The editor's undo history changed (EditorUndoRedoManager `history_changed`
## or `version_changed`), which is when Synchronize Scene Changes sends a step
## to the attached games. A step is the edited scene's own history moving to
## another version: a step of another history, a history cleared, and the
## second signal for the same step are none.
func note_history_step() -> void:
	if _item != SCENES:
		return
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return
	var manager := FbCompat.undo_redo()
	var id := manager.get_object_history_id(root)
	var history := manager.get_history_undo_redo(id)
	if history == null:
		return
	var version := history.get_version()
	var stepped := id == _history_id_seen and version != _history_version_seen and history.get_history_count() > 0
	_history_id_seen = id
	_history_version_seen = version
	if stepped and _held and games.any_running():
		withheld.emit()


## Back on if this file turned it off: the plugin is leaving.
func release() -> void:
	_turn = false
	_game_is_behind = false
	_hold(false)


func is_held() -> bool:
	return _held


## Whether the item is on now. False when the item cannot be found.
func is_on() -> bool:
	var item := FbDebug.check_item(_item["shortcut"])
	return not item.is_empty() and (item["menu"] as PopupMenu).is_item_checked(item["index"])


func _follow() -> void:
	if not games.any_running():
		_game_is_behind = false
	elif _turn:
		_game_is_behind = true
	_hold(_turn or _game_is_behind)
	var now := {"held": _held, "on": is_on()}
	if now != _said:
		_said = now
		changed.emit()


## Off while `off` is true, and back on once it is false if it was this file
## that turned it off.
func _hold(off: bool) -> void:
	if off == _held:
		return
	var item := FbDebug.check_item(_item["shortcut"])
	if item.is_empty():
		if off:
			_fail("menu_item_missing" if FbCompat.shortcut(_item["shortcut"]) != null else "shortcut_missing")
		return
	var popup: PopupMenu = item["menu"]
	var index: int = item["index"]
	if off:
		if not popup.is_item_checked(index):
			return
		popup.id_pressed.emit(popup.get_item_id(index))
		_held = not popup.is_item_checked(index)
		if not _held:
			_fail("item_stayed_on")
			return
	else:
		if not popup.is_item_checked(index):
			popup.id_pressed.emit(popup.get_item_id(index))
		_held = false
	EditorInterface.get_editor_settings().set_project_metadata(HELD_SECTION, _item["held_key"], _held)


## The item is not held: the plugin is told once per reason.
func _fail(why: String) -> void:
	if _failed_said.has(why):
		return
	_failed_said[why] = true
	push_warning("flockbay_editor: %s could not be held off (%s)" % [_item["name"], why])
	hold_failed.emit(why)


## The editor's debugger sessions: a game attached to this editor, the
## creator's Play and an agent's run alike.
class FbGames extends EditorDebuggerPlugin:
	## A session started or stopped.
	signal sessions_changed

	func _setup_session(session_id: int) -> void:
		var session := get_session(session_id)
		if session == null:
			return
		session.started.connect(func() -> void: sessions_changed.emit())
		session.stopped.connect(func() -> void: sessions_changed.emit())

	func any_running() -> bool:
		for session: EditorDebuggerSession in get_sessions():
			if session.is_active():
				return true
		return false
