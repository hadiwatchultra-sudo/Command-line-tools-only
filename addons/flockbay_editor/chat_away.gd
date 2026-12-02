@tool
extends RefCounted
## The chat where the editor has no dock to hold it: Godot older than 4.6 has
## no EditorDock, and an editor without the WebView extension cannot show the
## page. The chat is then always in Flockbay's window. This says to it, through
## the app, what the dock says to its page while the chat is away (chat_dock.gd
## `_post`), and answers what the window says to the editor as the dock does
## (`take_window_message`), so the plugin talks to either the same way.

const FbChatAsks := preload("chat_asks.gd")

## The window's page asked for one of the editor's screens.
signal screen_asked(name: String)
## The window's page said what a start the app is making waits on.
signal game_starting_said(line: String)
## The window's page handed the editor the keyboard.
signal editor_keyboard_asked

## Sends the app what the dock would post into its page: `(message: String,
## front: bool) -> bool`, the JSON text, and whether the window comes forward
## for it. Set by the plugin.
var send_while_away := Callable()

## What a page hears as it loads, said again when the window asks for it.
var _selection: Variant = null
var _screen := ""
var _game_stale := false


func _post(message: String, front := false) -> bool:
	return send_while_away.is_valid() and bool(send_while_away.call(message, front))


## One of the editor's commands, by its editorCommands.ts name. False when the
## app could not be told.
func post_command(command_name: String, front := false) -> bool:
	return _post(JSON.stringify({"editorCommand": {"name": command_name}}), front)


func post_screen(screen_name: String) -> void:
	_screen = screen_name
	_post(JSON.stringify({"editorScreen": screen_name}))


func post_game_stale(stale: bool) -> void:
	_game_stale = stale
	_post(JSON.stringify({"gameStale": stale}))


func post_selection(selection: Variant) -> void:
	_selection = selection
	_post(JSON.stringify({"editorSelection": selection}))


## A res:// path the editor names, opened where the window's page decides, or
## here when the app cannot be told.
func open_path(path: String, line: int) -> void:
	var ask := {"path": path}
	if line > 0:
		ask["line"] = line
	if not _post(JSON.stringify({"openPath": ask})):
		FbChatAsks.open_in_editor(ask)


## What Flockbay's window says to the editor (the app's `windowMessage`): the
## asks the dock answers for it, answered the same way. The dock page's own
## (its file dialogs, its zoom, the keyboard's return to it) have no page here.
func take_window_message(message: String) -> void:
	var parsed: Variant = JSON.parse_string(message)
	if not (parsed is Dictionary):
		return
	var said := parsed as Dictionary
	var screen: Variant = said.get("showScreen")
	if screen is Dictionary and (screen as Dictionary).get("name") is String:
		screen_asked.emit((screen as Dictionary)["name"])
		return
	var starting: Variant = said.get("gameStarting")
	if starting is Dictionary:
		var line: Variant = (starting as Dictionary).get("line")
		game_starting_said.emit(line if line is String else "")
		return
	var state_asked: Variant = said.get("editorStateAsked")
	if state_asked is bool and state_asked:
		post_selection(_selection)
		if _screen != "":
			post_screen(_screen)
		post_game_stale(_game_stale)
		return
	var focus_editor: Variant = said.get("focusEditor")
	if focus_editor is bool and focus_editor:
		editor_keyboard_asked.emit()
		return
	var editor_key: Variant = said.get("editorKey")
	if editor_key is Dictionary:
		if FbChatAsks.types_in_the_editor(editor_key):
			editor_keyboard_asked.emit()
		FbChatAsks.press_editor_key(editor_key)
		return
	var open_in_editor: Variant = said.get("openInEditor")
	if open_in_editor is Dictionary:
		FbChatAsks.open_in_editor(open_in_editor)
