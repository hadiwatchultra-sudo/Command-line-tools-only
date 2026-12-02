@tool
extends RefCounted
## Answers an agent's requests to the editor. The app sends each one as
## `{"agentRequest": {"id", "method", "params"}}` over the plugin's line to it,
## and this sends back exactly one `agentReply` with the same id: `result`, or
## `error` with a `code` and a `message` the agent can act on.
##
## `editor.ping` is answered here. Every other method is
## `editor.<topic>.<verb>` and goes to the command set `<topic>.gd` in this
## folder, which declares `const TOPIC := "<topic>"`, its own file name, and
## `func handle(verb, params)`. Each is loaded and made, with the host plugin,
## on the first request for its topic, so none of them is compiled while the
## editor opens. A new topic is a new file here; a helper, which declares no
## `TOPIC`, is never answered as one.
##
## A command set answers with any JSON value, or with `failure(code, message)`.
## It may be a coroutine: requests do not wait for each other.
##
## A command set that waits (for a scan to land, for a frame to draw) is a
## suspended GDScript function, and Godot cancels every suspended function of
## a script it reloads, with a warning in its log and nothing else. It reloads
## every script when it loads, unloads or reloads a GDExtension, which a scan
## does when it finds one a Play has just put in the game. So nothing here
## waits on a command set: a request whose command set suspended is kept in
## `_waiting`, answered when the command set completes, and looked at every
## frame (`poll`). One whose function Godot has dropped is asked again when
## its command set names the verb in `ASK_AGAIN`, and is otherwise answered
## `editor_request_cancelled`, so every request the editor began gets its one
## reply.

const FbCompat := preload("../editor_compat.gd")

const FAILURE_KEY := "__flockbay_agent_failure__"
## What a suspended GDScript function is, as a call that did not finish
## returns it. Its `completed` signal carries the function's return value.
const SUSPENDED_CLASS := "GDScriptFunctionState"
## How many times one request is asked again before it is answered
## `editor_request_cancelled`.
const ASKED_AGAIN_MOST := 3

var _host: EditorPlugin
## The folder the command sets are read from: this script's own.
var _folder := ""
## The command sets made so far, by topic.
var _commands := {}
## The topics whose file is here but does not compile in this engine, with the
## line Godot reported about it ("" before Godot 4.5, which has no Logger).
var _unloadable := {}
## Requests whose command set suspended and has not completed, by id:
## `{method, params, running, again}`. `running` is a weak reference to the
## suspended function: Godot frees it when it cancels it.
var _waiting := {}
## What an agent may not change (`policy.gd`), as the app sends it in
## `agentPolicy`. Every command set that declares `var policy` is handed this
## one; until the app's list arrives it refuses every write.
var _policy: RefCounted = null


func _init(host: EditorPlugin) -> void:
	_host = host
	_folder = get_script().resource_path.get_base_dir()
	# Made now: the app sends its list with the hello, before any request.
	var policy_script := load(_folder.path_join("policy.gd")) as GDScript
	if policy_script != null:
		_policy = policy_script.new()


## The command set for `topic`, made on its first request: `<topic>.gd` in
## this folder when that file declares `TOPIC` as `topic`. Null for a topic no
## file answers, a helper's name among them.
func _command(topic: String) -> Object:
	if _commands.has(topic):
		return _commands[topic]
	if not topic.is_valid_identifier() or _unloadable.has(topic):
		return null
	var path := _folder.path_join(topic + ".gd")
	if not ResourceLoader.exists(path):
		return null
	var capture: Object = FbCompat.new_capture(_folder.path_join("error_capture.gd"))
	FbCompat.listen(capture)
	var script := load(path) as GDScript
	FbCompat.stop_listening(capture)
	if script == null or not script.can_instantiate():
		_unloadable[topic] = cause(capture.take())
		return null
	var declared: Variant = script.get_script_constant_map().get("TOPIC")
	if not (declared is String and declared == topic):
		return null
	var command: Object = script.new(_host)
	if _policy != null and "policy" in command:
		command.policy = _policy
	_commands[topic] = command
	return command


## The editor's debug server held open where the app's Play attaches the game
## it starts, as `editor.debug.listen` answers it.
func listen_for_debugger() -> Variant:
	var command := _command("debug")
	return command.call("handle", "listen", {}) if command != null else null


## Pause Running Project on the game the app's Play attached: breaks it in the
## Debugger, or continues it there. False when none is attached, and the key
## is then left to the editor. The debug topic is only asked once a Play has
## made it.
func pause_or_continue_game() -> bool:
	var command: Object = _commands.get("debug")
	return command != null and command.call("pause_or_continue")


## The debug topic's command set (debug.gd), for the Game screen's bar, which
## sends Godot's Game view controls through it; null until a Play has made it.
func debugger() -> Object:
	return _commands.get("debug")


## The app's `agentPolicy` body: what an agent may not change.
func receive_policy(body: Dictionary) -> void:
	if _policy != null:
		_policy.receive(body)


## The line that says why a script did not compile, out of the errors Godot
## reported while it loaded: the first that is not only another script
## failing in turn, as "<message> (<file>:<line>)". "" when none was heard.
static func cause(errors: Array) -> String:
	var said: Array[String] = []
	for entry: Variant in errors:
		if entry is Dictionary and (entry as Dictionary).get("severity", "error") == "error":
			said.append("%s (%s:%d)" % [entry.get("message", ""), entry.get("file", ""), int(entry.get("line", 0))])
	for line in said:
		if not _cascades(line):
			return line
	return said[0] if not said.is_empty() else ""


static func _cascades(line: String) -> bool:
	for marker in ["Could not resolve", "Could not parse script", "Cannot infer the type", "Failed to compile depended scripts"]:
		if line.contains(marker):
			return true
	return false


## The answer a command set gives when the request cannot be done as asked.
static func failure(code: String, message: String) -> Dictionary:
	return {FAILURE_KEY: {"code": code, "message": message}}


## One `agentRequest` body from the app.
func answer(request: Dictionary) -> void:
	var id: Variant = request.get("id")
	var method := str(request.get("method", ""))
	var params: Variant = request.get("params", {})
	# Said before the work starts: a request that holds the editor's main thread
	# answers nothing until it is done, and the app can then tell it was begun
	# from one the editor never read.
	if _host.has_method("send_to_app_now"):
		_host.send_to_app_now("agentBegan", {"id": id})
	_start(id, method, params if params is Dictionary else {}, 0)


## Every frame, from the plugin: a waiting request whose suspended function
## is gone and never completed was cancelled by a script reload. It is asked
## again where that is safe, and answered where it is not.
func poll() -> void:
	if _waiting.is_empty():
		return
	for id: Variant in _waiting.keys():
		var request: Dictionary = _waiting[id]
		if (request["running"] as WeakRef).get_ref() != null:
			continue
		_waiting.erase(id)
		var method: String = request["method"]
		var again: int = request["again"]
		if _asks_again(method) and again < ASKED_AGAIN_MOST:
			_start(id, method, request["params"], again + 1)
		elif _asks_again(method):
			_reply(id, failure("editor_request_cancelled", "Godot cancelled the editor's work on %s %d times before it could answer, as it does each time it reloads its scripts. Nothing was changed. Ask again." % [method, again + 1]))
		else:
			_reply(id, failure("editor_request_cancelled", "Godot cancelled the editor's work on %s before it could answer, as it does when it reloads its scripts (after loading a new extension, for one). The change may already be made: read the file or scene before asking for it again." % method))


## Runs the request. One that finishes at once is answered now; one that
## suspends is kept until it completes or Godot drops it.
func _start(id: Variant, method: String, params: Dictionary, again: int) -> void:
	var outcome: Variant
	var parts := method.split(".", false, 2)
	var command: Object = _command(parts[1]) if parts.size() == 3 and parts[0] == "editor" else null
	if method == "editor.ping":
		outcome = _ping()
	elif command != null:
		# Called by name, through Object.call: a command set that waits hands
		# its suspended function back here. A call GDScript resolves itself
		# would suspend this function with it, or be refused as a missing await.
		outcome = command.call("handle", parts[2], params)
	elif parts.size() == 3 and _unloadable.has(parts[1]):
		var line: String = _unloadable[parts[1]]
		outcome = failure("commands_unloadable", "Godot %s could not compile the editor's %s commands (%s.gd), so %s is unavailable on this engine. %s" % [
			Engine.get_version_info().get("string", ""), parts[1], parts[1], method,
			"Godot says: %s" % line if not line.is_empty() else "Godot printed why in the editor's Output panel."])
	else:
		outcome = failure("unknown_method", "The editor does not answer %s. The app and its editor may be from different builds: reopen the game." % method)
	if not _is_suspended(outcome):
		_reply(id, outcome)
		return
	_waiting[id] = {"method": method, "params": params, "running": weakref(outcome), "again": again}
	(outcome as Object).connect("completed", _completed.bind(id), CONNECT_ONE_SHOT)


## A waiting request's command set returned.
func _completed(result: Variant, id: Variant) -> void:
	if _waiting.erase(id):
		_reply(id, result)


func _reply(id: Variant, result: Variant) -> void:
	if result is Dictionary and (result as Dictionary).has(FAILURE_KEY):
		_host.send_to_app("agentReply", {"id": id, "error": result[FAILURE_KEY]})
	else:
		_host.send_to_app("agentReply", {"id": id, "result": result})


static func _is_suspended(outcome: Variant) -> bool:
	return outcome is Object and (outcome as Object).is_class(SUSPENDED_CLASS)


## Whether the method's command set says a request for it that was cancelled
## can be asked again: `const ASK_AGAIN`, the verbs that change nothing
## before their last wait.
func _asks_again(method: String) -> bool:
	var parts := method.split(".", false, 2)
	var command: Object = _command(parts[1]) if parts.size() == 3 else null
	if command == null:
		return false
	var script := command.get_script() as GDScript
	var verbs: Variant = script.get_script_constant_map().get("ASK_AGAIN") if script != null else null
	return verbs is Array and parts[2] in (verbs as Array)


func _ping() -> Dictionary:
	var edited := EditorInterface.get_edited_scene_root()
	return {
		"godotVersion": Engine.get_version_info().get("string", ""),
		"projectPath": ProjectSettings.globalize_path("res://"),
		"projectName": str(ProjectSettings.get_setting("application/config/name", "")),
		"openScenes": Array(EditorInterface.get_open_scenes()),
		"editedScene": edited.scene_file_path if edited != null else "",
		"mainScreen": _main_screen(),
	}


## Which screen the creator is looking at. The editor's own screens are found
## by their class under the main screen, as Godot 4.7.2 names them; the Game
## screen is the host's.
func _main_screen() -> String:
	if _host.has_method("is_playing") and _host.is_playing():
		return "Game"
	for child in FbCompat.editor_screens().get_children():
		if child is Control and (child as Control).visible:
			match child.get_class():
				"Node3DEditor":
					return "3D"
				"CanvasItemEditor":
					return "2D"
				"ScriptEditor":
					return "Script"
	return ""
