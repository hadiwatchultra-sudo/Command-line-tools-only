@tool
extends RefCounted
## `editor.debug.listen`: asked by the app's Play, not by an agent's tool,
## right before it starts the game. It has Godot's own debug server listening
## and answers where, so the game the app starts attaches to this editor as a
## game Godot's own runner started would: its prints in Output, its errors
## with their stacks in the Debugger, breakpoints from the Script editor and
## the remote scene tree.
##
## In every view. A game stopped at a breakpoint says so in the Debugger and
## nowhere else, so in a view that shows no bottom panel the game is attached
## and never stopped: its prints, its errors with their stacks and its remote
## scene tree reach the editor, breakpoints are skipped and error breaks
## ignored, and a game that is stopped anyway, or when the view changes to
## such a one, is continued (`_keep_running_where_unseen`).
##
## Godot's runner starts the server for each run and ends it with the run
## (`EditorRunBar::_run_scene`, editor_run_bar.cpp:255-375). The app starts
## the game here, so the server is held open the way Godot offers for a game
## started outside it: Debug > Keep Debug Server Open
## (debugger_editor_plugin.cpp:94-97, 199-206), which is pressed through the
## menu because `EditorDebuggerNode::set_keep_open` and `start`
## (editor_debugger_node.cpp:264-303) are not bound for scripts. The server
## then takes whoever connects (:403-439), up to four sessions.
##
## A game stopped at a breakpoint or a script error is told to the app as it
## happens (`debuggerHold`): Godot's reason, and the script, line and
## function at the top of the stack, so an agent's call to the game answers
## that at once instead of waiting out its time. Nothing here continues or
## steps a game an agent asks about; the hold is the developer's.
##
## Godot's own Game view is off in every view, so the Game screen's bar
## carries its controls (Suspend, Next Frame, Input / 2D / 3D, the camera
## override) and they reach the attached game here, as the same messages the
## Game view sends (`set_game_suspended` and those after it).
##
## The class, icon, shortcut and signal names reached for are Godot 4.7.2's.

const FbAgent := preload("agent.gd")
const FbHostedView := preload("../hosted_view.gd")
const FbCompat := preload("../editor_compat.gd")

const TOPIC := "debug"

## The Debug menu's Keep Debug Server Open, by the name the editor's settings
## keep its shortcut under: the menu's words are translated.
const KEEP_OPEN_SHORTCUT := "editor/keep_server_open"
## Where the server listens: the editor's own settings, which
## `EditorDebuggerServerTCP::start` reads (editor_debugger_server.cpp:81-113).
const HOST_SETTING := "network/debug/remote_host"
const PORT_SETTING := "network/debug/remote_port"
const HOST := "127.0.0.1"
## The part of the editor's frame the Debugger lives in (hosted_view.gd
## `CHROME`).
const BOTTOM_PANEL := "EditorBottomPanel"
## One tab of the Debugger, a session each.
const SESSION_CLASS := "ScriptEditorDebugger"
## The Debugger's two toggles show their state as an icon
## (script_editor_debugger.cpp:96-118), which is how they are read: their
## tooltips are translated.
const SKIP_ON_ICON := "DebugSkipBreakpointsOn"
const SKIP_OFF_ICON := "DebugSkipBreakpointsOff"
const IGNORE_ON_ICON := "NotificationDisabled"
const IGNORE_OFF_ICON := "Notification"
## How often a game stopped where nobody can see why is looked for.
const UNSEEN_CHECK_SECONDS := 0.5
const PAUSED_TEXT := "The game is paused in the debugger. Continue in the Debugger panel resumes it; Stop (F8) ends the run."
## The most stack frames a hold names.
const HOLD_FRAMES_MOST := 10
## Marks a session's tab whose signals the hold is told from.
const HOLD_HEARD_META := &"flockbay_hold_heard"

## What Godot's own runner opens in the bottom panel when a game starts
## (`EditorNode::_project_run_started`, editor_node.cpp:5499-5510), as Editor
## Settings > Run > Bottom Panel > Action on Play says: Output by default.
const ACTION_ON_PLAY_SETTING := "run/bottom_panel/action_on_play"
const ACTION_ON_PLAY_OPEN_OUTPUT := 1
const ACTION_ON_PLAY_OPEN_DEBUGGER := 2
## The Debug menu's run options, by the keys the editor keeps them under in
## the project's metadata, and the flag Godot's runner passes for each
## (`EditorRun::run`, editor_run.cpp).
const DEBUG_DRAW_FLAGS := {
	"run_debug_collisions": "--debug-collisions",
	"run_debug_paths": "--debug-paths",
	"run_debug_navigation": "--debug-navigation",
	"run_debug_avoidance": "--debug-avoidance",
	"run_debug_canvas_redraw": "--debug-canvas-item-redraw",
}
## Project Settings › Editor › Run › Main Run Args, which Godot's runner puts
## on the game's command line.
const MAIN_RUN_ARGS_SETTING := "editor/run/main_run_args"

## Godot's Game view controls, as its toolbar sends them to the game's
## `SceneDebugger` (game_view_plugin.cpp `GameViewDebugger`,
## scene_debugger.cpp `_init_message_handlers`).
const GAME_SUSPEND := "scene:suspend_changed"
const GAME_NEXT_FRAME := "scene:next_frame"
const GAME_NODE_SELECT_SETUP := "scene:runtime_node_select_setup"
const GAME_NODE_TYPE := "scene:runtime_node_select_set_type"
const GAME_SELECTION_VISIBLE := "scene:runtime_node_select_set_visible"
const GAME_SELECT_MODE := "scene:runtime_node_select_set_mode"
const GAME_SELECT_AVOID_LOCKED := "scene:runtime_node_select_set_avoid_locked"
const GAME_SELECT_PREFER_GROUP := "scene:runtime_node_select_set_prefer_group"
const GAME_CAMERA_OVERRIDE := "scene:override_cameras"
const GAME_RESET_CAMERA_2D := "scene:runtime_node_select_reset_camera_2d"
const GAME_RESET_CAMERA_3D := "scene:runtime_node_select_reset_camera_3d"
## `RuntimeNodeSelect::NodeType`: the game takes input, or a click in it
## selects a 2D or a 3D node (runtime_node_select.h).
const NODE_TYPE_INPUT := 0
const NODE_TYPE_2D := 1
const NODE_TYPE_3D := 2
## Where Godot's Game view keeps its selection options for the project.
const GAME_VIEW_META := "game_view"
## The editor settings the Game view hands a session for in-game selection
## and the in-game camera (`GameViewDebugger::_session_started`); the game
## reads each with a default of its own.
const GAME_VIEW_SETTINGS: Array[String] = [
	"debugger/max_node_selection",
	"editors/2d/selection_rectangle_color",
	"editors/panning/2d_editor_panning_scheme",
	"editors/panning/simple_panning",
	"editors/panning/warped_mouse_panning",
	"editors/panning/2d_editor_pan_speed",
	"editors/polygon_editor/point_grab_radius",
	"editors/3d/default_fov",
	"editors/3d/default_z_near",
	"editors/3d/default_z_far",
	"editors/3d/navigation/invert_x_axis",
	"editors/3d/navigation/invert_y_axis",
	"editors/3d/navigation/warped_mouse_panning",
	"editors/3d/navigation/pan_mouse_button",
	"editors/3d/freelook/freelook_activation_modifier",
	"editors/3d/freelook/freelook_navigation_scheme",
	"editors/3d/freelook/freelook_base_speed",
	"editors/3d/freelook/freelook_sensitivity",
	"editors/3d/freelook/freelook_inertia",
	"editors/3d/freelook/freelook_speed_zoom_link",
	"editors/3d/freelook/freelook_invert_y_axis",
	"editors/3d/navigation/orbit_mouse_button",
	"editors/3d/navigation_feel/orbit_sensitivity",
	"editors/3d/navigation_feel/orbit_inertia",
	"editors/3d/navigation/zoom_style",
	"editors/3d/navigation_feel/zoom_inertia",
	"editors/3d/navigation/zoom_mouse_button",
	"editors/3d/navigation_feel/translation_sensitivity",
	"editors/3d/navigation_feel/translation_inertia",
	"editors/3d/navigation_feel/angle_snap_threshold",
	"editors/3d/navigation/emulate_3_button_mouse",
	"editors/3d/navigation/emulate_numpad",
	"editors/3d/selection_box_color",
]
## The shortcuts it hands over the same way, as key lists
## (`DebuggerMarshalls::serialize_key_shortcut`).
const GAME_VIEW_SHORTCUTS: Array[String] = [
	"canvas_item_editor/pan_view",
	"spatial_editor/decrease_fov",
	"spatial_editor/increase_fov",
	"spatial_editor/reset_fov",
	"spatial_editor/viewport_pan_modifier_1",
	"spatial_editor/viewport_pan_modifier_2",
	"spatial_editor/viewport_orbit_modifier_1",
	"spatial_editor/viewport_orbit_modifier_2",
	"spatial_editor/viewport_orbit_snap_modifier_1",
	"spatial_editor/viewport_orbit_snap_modifier_2",
	"spatial_editor/viewport_zoom_modifier_1",
	"spatial_editor/viewport_zoom_modifier_2",
	"spatial_editor/freelook_forward",
	"spatial_editor/freelook_backwards",
	"spatial_editor/freelook_left",
	"spatial_editor/freelook_right",
	"spatial_editor/freelook_up",
	"spatial_editor/freelook_down",
	"spatial_editor/freelook_toggle",
	"spatial_editor/freelook_speed_modifier",
	"spatial_editor/freelook_slow_modifier",
]
## And the two colours of a box selection, from the editor's theme.
const GAME_VIEW_COLORS: Array[String] = ["box_selection_fill_color", "box_selection_stroke_color"]

var _host: EditorPlugin
## The port this editor's debug server was last started on by this file; 0
## until it has been.
var _port := 0
var _watch: FbWatch = null
var _timer: Timer = null
## Each held session's hold, by its tab's instance id: {reason, error, file,
## line, function, stack}.
var _holds := {}


func _init(host: EditorPlugin) -> void:
	_host = host
	_watch = FbCompat.instance_of(FbWatch)
	_watch.paused.connect(_on_paused)
	_watch.session_added.connect(_watch_stop_requests)
	host.add_debugger_plugin(_watch)
	_timer = Timer.new()
	_timer.name = "FlockbayDebuggerWatch"
	_timer.wait_time = UNSEEN_CHECK_SECONDS
	_timer.autostart = true
	_timer.timeout.connect(_keep_running_where_unseen)
	# Made on the first request for this topic, which can arrive while the
	# host plugin is in the middle of a frame.
	host.add_child.call_deferred(_timer)
	_watch_stop_requests()


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	if is_instance_valid(_timer):
		_timer.queue_free()
	if is_instance_valid(_host) and _watch != null:
		_host.remove_debugger_plugin(_watch)


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"listen":
			return listen(params)
	return FbAgent.failure("unknown_method", "The editor has no debug request called %s." % verb)


## Whether a game is attached to this editor's Debugger now.
func game_attached() -> bool:
	return _attached_session() != null


## Pause Running Project (F7): the attached game stops where it is, in the
## Debugger, or goes on when it is stopped there, as the run bar's Pause does
## for a game Godot's runner started. The debugger's own commands, as its
## Break and Continue send them (script_editor_debugger.cpp `debug_break`,
## `debug_continue`). False when no game is attached.
func pause_or_continue() -> bool:
	var session := _attached_session()
	if session == null:
		return false
	session.send_message("continue" if session.is_breaked() else "break", [])
	return true


func _attached_session() -> EditorDebuggerSession:
	if _watch == null:
		return null
	for session: EditorDebuggerSession in _watch.get_sessions():
		if session != null and session.is_active():
			return session
	return null


## Suspend on the Game screen's bar: the attached game's SceneTree stops
## processing, or goes on, as Godot's Game view Suspend does. Each of these
## answers false when no game is attached.
func set_game_suspended(suspended: bool) -> bool:
	return _to_game_view(GAME_SUSPEND, [suspended])


## Next Frame: one frame of a suspended game.
func game_next_frame() -> bool:
	return _to_game_view(GAME_NEXT_FRAME, [])


## Input, 2D or 3D (`NODE_TYPE_*`): whether a click in the running game is
## the game's, or selects the 2D or 3D node under it into the Remote tree and
## the Inspector. 2D and 3D turn the game's input off, as in Godot.
func set_game_node_type(node_type: int) -> bool:
	return _to_game_view(GAME_NODE_TYPE, [node_type])


## The camera override, manipulated in the game as the Game view's default
## (Manipulate In-Game): while 2D or 3D is picked, the mouse pans and zooms
## the 2D override camera or flies the 3D one.
func set_game_camera_override(enabled: bool) -> bool:
	return _to_game_view(GAME_CAMERA_OVERRIDE, [enabled, false])


## Puts the overriding 2D or 3D camera back where the game's own is.
func reset_game_camera(three_d: bool) -> bool:
	return _to_game_view(GAME_RESET_CAMERA_3D if three_d else GAME_RESET_CAMERA_2D, [])


## Sends one of the Game view's messages to every attached game. Godot's Game
## view sets a session's in-game selection up only while its own feature is
## on, which no view leaves it, so a session is set up here the first time it
## is sent one, with what the Game view would have sent it as it started: the
## settings, game input on, and the project's selection options. Until then
## the game is as Godot's runner leaves it.
func _to_game_view(message: String, data: Array) -> bool:
	if _watch == null:
		return false
	var sent := false
	for session: EditorDebuggerSession in _watch.get_sessions():
		if session == null or not session.is_active():
			continue
		if _watch.take_game_view_setup(session):
			_set_up_game_view(session)
		session.send_message(message, data)
		sent = true
	return sent


func _set_up_game_view(session: EditorDebuggerSession) -> void:
	var settings := EditorInterface.get_editor_settings()
	session.send_message(GAME_NODE_SELECT_SETUP, [_game_view_settings()])
	session.send_message(GAME_NODE_TYPE, [NODE_TYPE_INPUT])
	session.send_message(GAME_SELECTION_VISIBLE, [not bool(settings.get_project_metadata(GAME_VIEW_META, "hide_selection", false))])
	session.send_message(GAME_SELECT_MODE, [int(settings.get_project_metadata(GAME_VIEW_META, "select_mode", 0))])
	session.send_message(GAME_SELECT_AVOID_LOCKED, [bool(settings.get_project_metadata(GAME_VIEW_META, "selection_avoid_locked", false))])
	session.send_message(GAME_SELECT_PREFER_GROUP, [bool(settings.get_project_metadata(GAME_VIEW_META, "selection_prefer_group", false))])


static func _game_view_settings() -> Dictionary:
	var settings := EditorInterface.get_editor_settings()
	var handed := {}
	for key: String in GAME_VIEW_SETTINGS:
		if settings.has_setting(key):
			handed[key] = settings.get_setting(key)
	for key: String in GAME_VIEW_SHORTCUTS:
		var shortcut := FbCompat.shortcut(key)
		if shortcut != null:
			handed[key] = _shortcut_keys(shortcut)
	var theme := EditorInterface.get_editor_theme()
	for key: String in GAME_VIEW_COLORS:
		handed[key] = theme.get_color(key, &"Editor")
	return handed


## A shortcut as the game reads one: a physical-key flag and the key with its
## modifiers, for each key event (debugger_marshalls.cpp
## `serialize_key_shortcut`).
static func _shortcut_keys(shortcut: Shortcut) -> Array:
	var keys := []
	if shortcut == null:
		return keys
	for event in shortcut.events:
		var key := event as InputEventKey
		if key == null:
			continue
		if key.physical_keycode != KEY_NONE:
			keys.append(true)
			keys.append(int(key.get_physical_keycode_with_modifiers()))
		else:
			keys.append(false)
			keys.append(int(key.get_keycode_with_modifiers()))
	return keys


## What the Debug menu and the project add to a run of Godot's own runner:
## the flags of the run options ticked in Debug, and Main Run Args as written.
## The app passes them on a run the developer pressed.
static func _run_options() -> Dictionary:
	var settings := EditorInterface.get_editor_settings()
	var flags: Array[String] = []
	for key: String in DEBUG_DRAW_FLAGS:
		if settings.get_project_metadata("debug_options", key, false):
			flags.append(DEBUG_DRAW_FLAGS[key])
	return {"debugFlags": flags, "runArgs": str(ProjectSettings.get_setting(MAIN_RUN_ARGS_SETTING, ""))}


## `{uri, breakpoints, skipBreakpoints, ignoreErrorBreaks, debugFlags,
## runArgs}`: where a game started now connects to (`--remote-debug`), and
## what Godot's own runner would put on its command line beside it
## (editor_run.cpp): the breakpoints set in the Script editor, the Debugger's
## two toggles, the Debug menu's run options and the Main Run Args.
## A refusal means nothing is listening for this run, and the game is started
## as it is with no debugger.
func listen(_params: Dictionary) -> Variant:
	if DisplayServer.get_name() == "headless" or not _host.has_method("view_name"):
		return FbAgent.failure("debugger_not_shown", "This editor runs with no window, so the game is not attached to its Debugger.")
	var shown := _debugger_is_shown()
	var item := _keep_open_item()
	if item.is_empty():
		return FbAgent.failure("editor_changed", "Debug > Keep Debug Server Open was not found in this editor's menus.")
	var popup: PopupMenu = item["menu"]
	var index: int = item["index"]
	if _port == 0 or not popup.is_item_checked(index) or not _is_taken(_port):
		var settings := EditorInterface.get_editor_settings()
		var kept_before: bool = settings.get_project_metadata("debug_options", "server_keep_open", false)
		if popup.is_item_checked(index):
			# Open on a port this file did not choose: closed first, so it opens
			# on the one chosen here. With a session still up it stays as it is,
			# and the check below says so.
			popup.id_pressed.emit(popup.get_item_id(index))
		var port := _free_port()
		if port == 0:
			return FbAgent.failure("no_port", "No loopback port was free for the debug server.")
		settings.set_setting(HOST_SETTING, HOST)
		settings.set_setting(PORT_SETTING, port)
		popup.id_pressed.emit(popup.get_item_id(index))
		# The menu keeps its choice with the project, and an editor that opens
		# with it on starts the server before this file has chosen a port. A
		# developer who turned it on themselves keeps it.
		settings.set_project_metadata("debug_options", "server_keep_open", kept_before)
		if not popup.is_item_checked(index) or not _is_taken(port):
			_port = 0
			return FbAgent.failure("not_listening", "The editor's debug server did not start on port %d." % port)
		_port = port
	var sessions := _sessions()
	_hear_stop_requests(sessions)
	# The first session's toggles are the ones Godot's own runner reads
	# (`EditorDebuggerNode::is_ignore_error_breaks`, editor_debugger_node.cpp
	# :648-654). They are the developer's: a game stops at a script error
	# unless Ignore Error Breaks is on, as it does under Godot's own runner.
	var first: Node = sessions[0] if not sessions.is_empty() else null
	var script_editor := EditorInterface.get_script_editor()
	if not shown:
		# Nothing on screen would show a hold, so nothing holds.
		var unseen := {"uri": "tcp://%s:%d" % [HOST, _port], "breakpoints": [], "skipBreakpoints": true, "ignoreErrorBreaks": true}
		unseen.merge(_run_options())
		return unseen
	_open_on_play()
	var answer := {
		"uri": "tcp://%s:%d" % [HOST, _port],
		"breakpoints": FbCompat.breakpoints(script_editor),
		"skipBreakpoints": _button_showing(first, SKIP_ON_ICON) != null,
		# A toggle that was not found reads as on: the game runs past an error,
		# as it does with no debugger.
		"ignoreErrorBreaks": _button_showing(first, IGNORE_OFF_ICON) == null,
	}
	answer.merge(_run_options())
	return answer


## Brings Output or the Debugger forward for a game about to start, or
## nothing, as the developer's Action on Play says. Both are docks of the
## bottom panel in 4.7 (`EditorLog`, `EditorDebuggerNode`), and a dock's
## `make_visible` is what Godot's runner calls through the dock manager.
func _open_on_play() -> void:
	var dock_class := ""
	match int(EditorInterface.get_editor_settings().get_setting(ACTION_ON_PLAY_SETTING)):
		ACTION_ON_PLAY_OPEN_OUTPUT:
			dock_class = "EditorLog"
		ACTION_ON_PLAY_OPEN_DEBUGGER:
			dock_class = "EditorDebuggerNode"
		_:
			return
	var docks := EditorInterface.get_base_control().find_children("*", dock_class, true, false)
	if not docks.is_empty() and docks[0].has_method("make_visible"):
		docks[0].call("make_visible")


## Whether the view in hand shows the bottom panel, where the Debugger is.
func _debugger_is_shown() -> bool:
	if DisplayServer.get_name() == "headless" or not is_instance_valid(_host) or not _host.has_method("view_name"):
		return false
	return not BOTTOM_PANEL in FbHostedView.new(_host.view_name()).hidden_chrome()


## `{menu, index}` of Keep Debug Server Open, or empty. Looked up on every
## ask: the editor rebuilds its menus when its settings change.
func _keep_open_item() -> Dictionary:
	return check_item(KEEP_OPEN_SHORTCUT)


## `{menu, index}` of the editor's checkable menu item whose shortcut is kept
## under `shortcut_name`, or empty.
## An editor older than 4.6 hands no script its shortcuts, so there the item is
## found by its words, as an English editor shows them (`CHECK_ITEM_WORDS`).
static func check_item(shortcut_name: String) -> Dictionary:
	var shortcut := FbCompat.shortcut(shortcut_name)
	var words: String = CHECK_ITEM_WORDS.get(shortcut_name, "") if not FbCompat.keeps_shortcuts() else ""
	if shortcut == null and words == "":
		return {}
	for bar in EditorInterface.get_base_control().find_children("*", "MenuBar", true, false):
		for menu in (bar as Node).get_children():
			var popup := menu as PopupMenu
			if popup == null:
				continue
			for index in popup.item_count:
				if not popup.is_item_checkable(index):
					continue
				if (shortcut != null and popup.get_item_shortcut(index) == shortcut) \
						or (shortcut == null and popup.get_item_text(index) == words):
					return {"menu": popup, "index": index}
	return {}


## The Debug menu's check items `check_item` is asked for, by the words Godot
## gives them, for an editor that keeps their shortcuts out of a script's reach.
const CHECK_ITEM_WORDS := {
	"editor/keep_server_open": "Keep Debug Server Open",
	"editor/sync_script_changes": "Synchronize Script Changes",
	"editor/sync_scene_changes": "Synchronize Scene Changes",
}


## A loopback port nothing listens on, from the system.
static func _free_port() -> int:
	var probe := TCPServer.new()
	if probe.listen(0, HOST) != OK:
		return 0
	var port := probe.get_local_port()
	probe.stop()
	return port


## Whether something listens on a loopback port: a second listener is
## refused. A connection would tell too, and the debug server would take it
## for a game.
static func _is_taken(port: int) -> bool:
	var probe := TCPServer.new()
	if probe.listen(port, HOST) != OK:
		return true
	probe.stop()
	return false


## Every session's tab in the Debugger, the first one first.
static func _sessions() -> Array[Node]:
	return EditorInterface.get_base_control().find_children("*", SESSION_CLASS, true, false)


## The button of a session's tab that shows this editor icon, or null.
static func _button_showing(session: Node, icon: String) -> Button:
	var theme := EditorInterface.get_editor_theme()
	if session == null or not theme.has_icon(icon, "EditorIcons"):
		return null
	var texture := theme.get_icon(icon, "EditorIcons")
	for node in session.find_children("*", "Button", true, false):
		if (node as Button).icon == texture:
			return node as Button
	return null


## The key the editor gives Stop Running Project is sent to every attached
## game, which asks to be stopped when it is pressed there
## (script_editor_debugger.cpp:1281-1282, scene_debugger.cpp:112-117). Godot
## answers by ending the game its own runner started and closing the session
## (script_editor_debugger.cpp:906-909). This game is the app's, so the app
## is asked: one Stop, wherever the key was pressed.
func _watch_stop_requests() -> void:
	_hear_stop_requests(_sessions())


func _hear_stop_requests(sessions: Array[Node]) -> void:
	for node in sessions:
		if node.has_signal("stop_requested") and not node.is_connected("stop_requested", _on_stop_requested):
			node.connect("stop_requested", _on_stop_requested)
		_hear_holds(node)


## A session's tab says why its game stopped (`breaked`: really, can debug,
## reason, has a stack), where (`stack_dump`, which follows the break), that
## it was an error (`debug_data` "error", between the two), and that the game
## ended (`stopped`). script_editor_debugger.cpp.
func _hear_holds(node: Node) -> void:
	if node.has_meta(HOLD_HEARD_META):
		return
	for name in ["breaked", "stack_dump", "debug_data", "stopped"]:
		if not node.has_signal(name):
			return
	node.set_meta(HOLD_HEARD_META, true)
	node.connect("breaked", _on_breaked.bind(node.get_instance_id()))
	node.connect("stack_dump", _on_stack_dump.bind(node.get_instance_id()))
	node.connect("debug_data", _on_debug_data.bind(node.get_instance_id()))
	node.connect("stopped", _on_session_stopped.bind(node.get_instance_id()))


func _on_breaked(really: bool, _can_debug: bool, reason: String, has_stack: bool, session: int) -> void:
	if not really:
		_release(session)
		return
	_holds[session] = {"reason": reason, "error": false}
	if not has_stack:
		_tell_hold()


func _on_debug_data(message: String, _data: Array, session: int) -> void:
	if message == "error" and _holds.has(session):
		_holds[session]["error"] = true


func _on_stack_dump(stack: Array, session: int) -> void:
	if not _holds.has(session):
		return
	var hold: Dictionary = _holds[session]
	var frames := []
	for frame in stack.slice(0, HOLD_FRAMES_MOST):
		if frame is Dictionary:
			frames.append({"file": str(frame.get("file", "")), "line": int(frame.get("line", 0)), "function": str(frame.get("function", ""))})
	if not frames.is_empty():
		hold["file"] = frames[0]["file"]
		hold["line"] = frames[0]["line"]
		hold["function"] = frames[0]["function"]
	hold["stack"] = frames
	_tell_hold()


func _on_session_stopped(session: int) -> void:
	_release(session)


func _release(session: int) -> void:
	if _holds.erase(session):
		_tell_hold()


## The app keeps one hold: a held session's, or none.
func _tell_hold() -> void:
	if not is_instance_valid(_host):
		return
	var hold: Variant = null
	for session in _holds:
		hold = _holds[session]
		break
	_host.send_to_app("debuggerHold", {"hold": hold})


func _on_stop_requested() -> void:
	if is_instance_valid(_host):
		_host.send_to_app("stop", {})


## A game stopped in the debugger: Godot brings the Debugger forward with the
## reason and opens the script at the line. One sentence says the rest, the
## first time a run stops.
func _on_paused() -> void:
	if _debugger_is_shown():
		FbCompat.toast(PAUSED_TEXT, FbCompat.TOAST_WARNING)


## A game stopped in the debugger while the view shows no Debugger is frozen
## with nothing on screen saying why, so it is continued and told to stop for
## nothing else. The debugger's own commands, as its Continue and its two
## toggles send them (remote_debugger.cpp:474-477, 543-548).
func _keep_running_where_unseen() -> void:
	if _watch == null or not is_instance_valid(_host) or _debugger_is_shown():
		return
	for session: EditorDebuggerSession in _watch.get_sessions():
		if session != null and session.is_active() and session.is_breaked():
			session.send_message("set_skip_breakpoints", [true])
			session.send_message("set_ignore_error_breaks", [true])
			session.send_message("continue", [])


## Hears every debug session of this editor.
class FbWatch extends EditorDebuggerPlugin:
	## A run stopped in the debugger for the first time.
	signal paused
	signal session_added

	## The sessions whose run has stopped once already, by id: stepping stops
	## the game again at every line.
	var _stopped_once := {}
	## The sessions whose run has its in-game selection set up, by the
	## session's instance id: once per run, since a second setup is refused by
	## the game.
	var _game_view_set_up := {}

	func _setup_session(session_id: int) -> void:
		var session := get_session(session_id)
		if session == null:
			return
		session.started.connect(_on_started.bind(session_id))
		session.breaked.connect(_on_breaked.bind(session_id))
		(func() -> void: session_added.emit()).call_deferred()

	func _on_started(session_id: int) -> void:
		_stopped_once.erase(session_id)
		var session := get_session(session_id)
		if session != null:
			_game_view_set_up.erase(session.get_instance_id())

	## Whether this session's run still needs the Game view's setup, which the
	## caller sends now: true once per run.
	func take_game_view_setup(session: EditorDebuggerSession) -> bool:
		if _game_view_set_up.has(session.get_instance_id()):
			return false
		_game_view_set_up[session.get_instance_id()] = true
		return true

	func _on_breaked(_can_debug: bool, session_id: int) -> void:
		if _stopped_once.has(session_id):
			return
		_stopped_once[session_id] = true
		paused.emit()
