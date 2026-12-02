extends Node

## The running game's line to an agent's tools, and nothing else.
##
## The app starts every Play run with its bridge's port and a token made for
## that run alone. This connects with them, says hello as the game, and
## answers each `agentRequest` the app sends with one `agentReply`. It sends
## nothing unasked and cannot ask the app for anything: the bridge closes a
## game socket that tries.
##
## Without both values it opens no socket, so a run the app did not start this
## way (a headless run) is never reached. It sleeps then, with only its exits
## handler made, so a link the game opens is captured, unless the run was
## handed input to play and a file to answer in (FLOCKBAY_RUN_INPUT_ANSWER, a
## headless run's): it loads its handlers, plays the input from the first frame
## and writes what it came to there.
##
## A run the app does not play at all carries no APP_RUN_ARGUMENT after
## Godot's `--` (the same game run by Godot's own editor, or exported): there
## this frees itself as it becomes ready, and reads nothing it was handed.
##
## `game.ping` is answered here, with the engine servers the run is on, what
## caps the frame rate, the frame time the game itself needs, the stats
## handler's peaks for the run so far,
## the time handler's state (who holds the pause, the time scale, the game
## tick), and the seed Play started the run with. Every other method is
## `game.<topic>.<verb>`
## and goes to the handler staged beside this file in `flockbay_play_agent/`:
## a script that declares `const TOPIC` and `func handle(verb, params)`. A new
## topic is a new file there; helpers without a `TOPIC` are left alone.
##
## A handler answers with any JSON value, or with `agent.failure(code,
## message)` for an answer the agent can act on. It may be a coroutine. An
## answer that is an object gets `at`, the moment of the game it is from,
## unless the handler set one.
##
## It keeps running while the game is paused: an agent reads a paused game,
## and a picture of one is still a picture.
##
## A run an agent started with input is told where that input is
## (`FLOCKBAY_PLAY_INPUT`, a file of `game.input.play`'s params). It is read
## at startup and handed to the input handler on the first frame this node
## processes, before the link to the app is even open, so its `at_ms` counts
## from the game's first frame; `game.input.opening` answers how it went.
## That file may instead name one request, `{method, params}` (such as
## `game.controls.forward`), answered from the first frame the same way, so a
## headless run can run any handler's check with no link.

## The argument the app ends the command line of every run it plays with.
const APP_RUN_ARGUMENT := "--flockbay-app-run"
const PORT_ENVIRONMENT := "FLOCKBAY_PLAY_LINK_PORT"
const TOKEN_ENVIRONMENT := "FLOCKBAY_PLAY_LINK_TOKEN"
const OPENING_INPUT_ENVIRONMENT := "FLOCKBAY_PLAY_INPUT"
## Where a run with no link writes what its opening input came to.
const OPENING_ANSWER_ENVIRONMENT := "FLOCKBAY_RUN_INPUT_ANSWER"
const RUN_SEED_ENVIRONMENT := "FLOCKBAY_RUN_SEED"
## A background run's id, which its hello names.
const RUN_ID_ENVIRONMENT := "FLOCKBAY_RUN_ID"
const HANDLER_FOLDER := "flockbay_play_agent"
## The handler that captures the game's links, made in every run the app plays.
const EXITS_HANDLER_FILE := "exits.gd"
## Answers carry pictures; requests carry input timelines.
const OUTBOUND_BUFFER_BYTES := 16 * 1024 * 1024
const INBOUND_BUFFER_BYTES := 4 * 1024 * 1024
const RECONNECT_SECONDS := 2
## The bridge's refusals: a hello it will not take (4001), a newer run in
## this one's place (4002), a frame a game may not send (4004). Asking again
## changes none of them.
const FINAL_CLOSE_CODES: Array[int] = [4001, 4002, 4004]
const FAILURE_KEY := "__flockbay_agent_failure__"
## How many of the latest drawn frames the frame times are averaged over: a
## few seconds at a capped rate, short enough that a change shows soon.
const FRAME_WINDOW := 120
## DisplayServer.VSyncMode by value, as the agent reads it.
const VSYNC_NAMES := {
	DisplayServer.VSYNC_DISABLED: "disabled",
	DisplayServer.VSYNC_ENABLED: "enabled",
	DisplayServer.VSYNC_ADAPTIVE: "adaptive",
	DisplayServer.VSYNC_MAILBOX: "mailbox",
}

var _url := ""
var _token := ""
var _answer_path := ""
var _peer: WebSocketPeer = null
var _open := false
var _retry_at_msec := 0
var _handlers := {}
## The handlers here that do not compile in this engine, by the topic their
## source declares, with the line Godot reported about each ("" before Godot
## 4.5, which has no Logger).
var _unloadable := {}
## The latest FRAME_WINDOW drawn frames, each [process, physics, render CPU,
## render GPU] in milliseconds, and the slot the next one takes.
var _frames: Array[PackedFloat64Array] = []
var _frame_slot := 0
## When this frame's first physics step and its process step began, in
## microseconds, -1 when not yet this frame, and the physics steps' time.
var _physics_began_usec := -1
var _process_began_usec := -1
var _frame_physics_ms := 0.0
## The input this run plays from its first frame, as read at startup (or the
## failure that says why it could not be read), until that frame hands it on;
## null when the run was started without input.
var _opening: Variant = null


func _ready() -> void:
	if not OS.get_cmdline_user_args().has(APP_RUN_ARGUMENT):
		process_mode = Node.PROCESS_MODE_DISABLED
		queue_free()
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	var port := OS.get_environment(PORT_ENVIRONMENT).strip_edges()
	_token = OS.get_environment(TOKEN_ENVIRONMENT).strip_edges()
	var linked := not port.is_empty() and not _token.is_empty()
	# A headless run handed input plays it with no link to answer through:
	# its answer goes to the file the app names for it.
	_answer_path = OS.get_environment(OPENING_ANSWER_ENVIRONMENT).strip_edges()
	if not linked and _answer_path.is_empty():
		# Nobody answers through this run, and nobody plays it: a link it opens
		# is still captured rather than opened on the creator's desktop.
		_load_handler(EXITS_HANDLER_FILE)
		set_process(false)
		return
	_load_handlers()
	# The root viewport's render time is measured in every run the agent
	# answers, linked or not, for the stats handler.
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	if linked:
		_url = "ws://127.0.0.1:%s/bridge" % port
		_time_frames()
	_opening = _read_opening()


func _process(_delta: float) -> void:
	if _opening != null:
		var opening: Dictionary = _opening
		_opening = null
		_play_opening(opening)
	if _url.is_empty():
		return
	if _peer == null:
		if Time.get_ticks_msec() >= _retry_at_msec:
			_connect()
		return
	_peer.poll()
	var state := _peer.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _open:
			_open = true
			var hello := {
				"token": _token,
				"role": "game",
				"pid": OS.get_process_id(),
				"godotVersion": Engine.get_version_info().get("string", ""),
			}
			# A background run says which it is, so it sits beside the Play
			# rather than replacing it.
			var run := OS.get_environment(RUN_ID_ENVIRONMENT).strip_edges()
			if run.is_valid_int():
				hello["run"] = run.to_int()
			_send({"hello": hello})
		while _peer.get_available_packet_count() > 0:
			var packet := _peer.get_packet()
			if _peer.was_string_packet():
				_receive(packet.get_string_from_utf8())
	elif state == WebSocketPeer.STATE_CLOSED:
		var code := _peer.get_close_code()
		_peer = null
		_open = false
		if code in FINAL_CLOSE_CODES:
			set_process(false)
			return
		_retry_at_msec = Time.get_ticks_msec() + RECONNECT_SECONDS * 1000


## The answer a handler gives when the request cannot be done as asked.
func failure(code: String, message: String) -> Dictionary:
	return {FAILURE_KEY: {"code": code, "message": message}}


## Another topic's handler, for a handler that finishes with its work (input
## that ends with a picture); null when that topic is not staged.
func handler(topic: String) -> Object:
	return _handlers.get(topic)


## The input Play named for this run: the params in its file, the failure
## that says why they cannot be played, or null when it named none.
func _read_opening() -> Variant:
	var path := OS.get_environment(OPENING_INPUT_ENVIRONMENT).strip_edges()
	if path.is_empty():
		return null
	var text := FileAccess.get_file_as_string(path)
	var opened := FileAccess.get_open_error()
	if opened != OK:
		return failure("bad_request", "The input Play was given could not be read from %s (%s), so none was played. Play again with input." % [path, error_string(opened)])
	var params: Variant = JSON.parse_string(text)
	if not (params is Dictionary):
		return failure("bad_request", "The input Play was given in %s is not a JSON object, so none was played. Play again with input." % path)
	return params


## Hands this run's input to the input handler, which plays it now and
## answers `game.input.opening` with how it went.
func _play_opening(opening: Dictionary) -> void:
	var input: Object = _handlers.get("input")
	if input == null:
		return
	if opening.has(FAILURE_KEY):
		input.end_opening(opening)
	elif opening.get("method") is String:
		var asked: Variant = opening.get("params", {})
		input.end_opening(await _dispatch(opening["method"], asked if asked is Dictionary else {}))
	else:
		await input.play_opening(opening)
	_write_opening_answer(await input.opening())


## Writes what the input this run was started with came to, for a run with no
## link (a headless one): its answer, or the failure in it, stamped with the
## moment it ended, whole, through a file beside it.
func _write_opening_answer(answer: Variant) -> void:
	if _answer_path.is_empty():
		return
	_stamp(answer)
	var file := FileAccess.open(_answer_path + ".tmp", FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(answer))
	file.close()
	DirAccess.rename_absolute(ProjectSettings.globalize_path(_answer_path + ".tmp"), ProjectSettings.globalize_path(_answer_path))


func _connect() -> void:
	_peer = WebSocketPeer.new()
	_peer.outbound_buffer_size = OUTBOUND_BUFFER_BYTES
	_peer.inbound_buffer_size = INBOUND_BUFFER_BYTES
	_open = false
	if _peer.connect_to_url(_url) != OK:
		_peer = null
		_retry_at_msec = Time.get_ticks_msec() + RECONNECT_SECONDS * 1000


func _load_handlers() -> void:
	var folder: String = get_script().resource_path.get_base_dir().path_join(HANDLER_FOLDER)
	var listener := _error_listener()
	if listener != null:
		OS.call(&"add_logger", listener)
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() == "gd":
			_load_handler(file, listener)
	if listener != null:
		OS.call(&"remove_logger", listener)


## One handler staged beside this file, by its file name, under the TOPIC it
## declares; a helper with none is left alone.
func _load_handler(file: String, listener: Object = null) -> void:
	var path: String = get_script().resource_path.get_base_dir().path_join(HANDLER_FOLDER).path_join(file)
	if not ResourceLoader.exists(path):
		return
	if listener != null:
		(listener.get(&"heard") as Array).clear()
	var script := load(path) as GDScript
	if script == null or not script.can_instantiate():
		var declared := RegEx.create_from_string("(?m)^const TOPIC\\s*:?=\\s*\"([^\"]+)\"").search(FileAccess.get_file_as_string(path))
		if declared != null:
			_unloadable[declared.get_string(1)] = _cause(listener.get(&"heard") if listener != null else [])
		return
	var topic: Variant = script.get_script_constant_map().get("TOPIC")
	if topic is String and not (topic as String).is_empty():
		_handlers[topic] = script.new(self)


## A Logger that keeps every error Godot reports while it is added, as
## "<message> (<file>:<line>)", in `heard`; null before Godot 4.5, which has
## no Logger. A script can extend Logger only where it exists, so this one is
## compiled from source there.
const ERROR_LISTENER := "extends Logger\n\nvar heard: Array = []\nvar _mutex := Mutex.new()\n\n\nfunc _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:\n\tif error_type == ERROR_TYPE_WARNING:\n\t\treturn\n\t_mutex.lock()\n\theard.append(\"%s (%s:%d)\" % [rationale if rationale != \"\" else code, file, line])\n\t_mutex.unlock()\n\n\nfunc _log_message(message: String, error: bool) -> void:\n\tpass\n"


static func _error_listener() -> Object:
	if not ClassDB.class_exists(&"Logger"):
		return null
	var script := GDScript.new()
	script.source_code = ERROR_LISTENER
	if script.reload() != OK:
		return null
	return script.new()


## The line that says why a handler did not compile: the first error heard
## that is not only another script failing in turn. "" when none was heard.
static func _cause(heard: Array) -> String:
	for line: Variant in heard:
		var text := str(line)
		if not (text.contains("Could not resolve") or text.contains("Could not parse script")
				or text.contains("Cannot infer the type") or text.contains("Failed to compile depended scripts")):
			return text
	return str(heard[0]) if not heard.is_empty() else ""


func _receive(text: String) -> void:
	var frame: Variant = JSON.parse_string(text)
	if not (frame is Dictionary) or not (frame as Dictionary).has("agentRequest"):
		return
	var request: Variant = frame["agentRequest"]
	if not (request is Dictionary):
		return
	_answer(request)


## One request, one reply. Requests do not wait for each other: a long input
## timeline and a quick read run side by side.
func _answer(request: Dictionary) -> void:
	var id: Variant = request.get("id")
	var method := str(request.get("method", ""))
	var params: Variant = request.get("params", {})
	var result: Variant = await _dispatch(method, params if params is Dictionary else {})
	if result is Dictionary and (result as Dictionary).has(FAILURE_KEY):
		_send({"agentReply": {"id": id, "error": result[FAILURE_KEY]}})
	else:
		_stamp(result)
		_send({"agentReply": {"id": id, "result": result}})


## Every answer names the moment of the game it is from, `at`, on the time
## handler's one clock (game time and the game tick), since the game runs on
## between calls and two answers otherwise read as one moment. An answer whose
## handler named its own moment (the frame a picture is of, where a timeline
## ended) keeps it; the rest are of the moment they are sent, which is the
## frame they were read on unless the handler awaited.
func _stamp(result: Variant) -> void:
	var time: Object = _handlers.get("time")
	if time != null and result is Dictionary and not (result as Dictionary).has("at"):
		result["at"] = time.stamp()


func _dispatch(method: String, params: Dictionary) -> Variant:
	if method == "game.ping":
		return _ping()
	var parts := method.split(".", false, 2)
	if parts.size() == 3 and parts[0] == "game" and _handlers.has(parts[1]):
		return await _handlers[parts[1]].handle(parts[2], params)
	if parts.size() == 3 and _unloadable.has(parts[1]):
		var line: String = _unloadable[parts[1]]
		return failure("commands_unloadable", "Godot %s could not compile the game's %s commands, so %s is unavailable on this engine. %s" % [
			Engine.get_version_info().get("string", ""), parts[1], method,
			"Godot says: %s" % line if not line.is_empty() else "Godot printed why in the game's output (flockbay_last_run)."])
	return failure("unknown_method", "The running game does not answer %s. The app and the game may be from different builds: press Play again." % method)


func _ping() -> Dictionary:
	var tree := get_tree()
	var scene := tree.current_scene
	var size := get_viewport().get_visible_rect().size
	var answer := {
		"scene": scene.scene_file_path if scene != null else "",
		"paused": tree.paused,
		"windowSize": [int(size.x), int(size.y)],
		"pid": OS.get_process_id(),
		"godotVersion": Engine.get_version_info().get("string", ""),
		"topics": _handlers.keys(),
		"engine": _engine(),
		"display": _display(),
		"frame": _frame(),
	}
	# Who holds the pause, the time scale and the game tick.
	var time: Object = _handlers.get("time")
	if time != null:
		answer["time"] = time.state()
	# The seed Play started this run with, which the Play shell gave seed().
	var run_seed := OS.get_environment(RUN_SEED_ENVIRONMENT).strip_edges()
	if run_seed.is_valid_int():
		answer["seed"] = run_seed.to_int()
	return answer


## The engine servers this run is on, as the run itself resolved them: the
## class of its 3D and of its 2D physics server beside what the project's
## setting for each says, the physics ticks a second, and the rendering method,
## driver and adapter in use, with the adapter's class as its driver reports
## it. A project that names no physics engine reads DEFAULT in its settings,
## which says nothing; the class is the server Godot created for it.
func _engine() -> Dictionary:
	return {
		"physics3d": _server_class("PhysicsServer3D"),
		"physics3dSetting": str(ProjectSettings.get_setting("physics/3d/physics_engine", "")),
		"physics2d": _server_class("PhysicsServer2D"),
		"physics2dSetting": str(ProjectSettings.get_setting("physics/2d/physics_engine", "")),
		"physicsTicksPerSecond": Engine.physics_ticks_per_second,
		"renderingMethod": str(RenderingServer.call(&"get_current_rendering_method")) if RenderingServer.has_method(&"get_current_rendering_method") else "",
		"renderingDriver": str(RenderingServer.call(&"get_current_rendering_driver_name")) if RenderingServer.has_method(&"get_current_rendering_driver_name") else "",
		"videoAdapter": RenderingServer.get_video_adapter_name(),
		"videoAdapterType": _adapter_type(),
	}


## The class of the GPU this run draws on as its driver reports it, or "" when
## the renderer does not say, as the Compatibility renderer does not.
static func _adapter_type() -> String:
	match RenderingServer.get_video_adapter_type():
		RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU:
			return "integrated"
		RenderingDevice.DEVICE_TYPE_DISCRETE_GPU:
			return "discrete"
		RenderingDevice.DEVICE_TYPE_VIRTUAL_GPU:
			return "virtual"
		RenderingDevice.DEVICE_TYPE_CPU:
			return "cpu"
	return ""


## The class of the server this process runs behind an engine singleton such
## as PhysicsServer3D, or "" when it cannot be told. A server a GDExtension
## provides reports its own class. A built-in one sits behind a wrapper that
## reports the singleton's class, and Godot registers a built-in server's class
## when it creates one: so it is the one class registered under the
## singleton's that is not an extension's. Measured on Godot 4.7.2.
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


## What caps how many frames a second this game can show here: the display's
## refresh rate with vsync, and Engine.max_fps. refreshHz is -1 when the OS
## does not say.
func _display() -> Dictionary:
	var screen := DisplayServer.window_get_current_screen()
	return {
		"refreshHz": snappedf(DisplayServer.screen_get_refresh_rate(screen), 0.01),
		"vsync": VSYNC_NAMES.get(DisplayServer.window_get_vsync_mode(), "unknown"),
		"maxFps": Engine.max_fps,
	}


## The time the game itself takes per drawn frame, averaged over the latest
## FRAME_WINDOW frames, none of which is waiting on the display: processMs
## from the start of the process step to the start of drawing, physicsMs
## from the frame's first physics step to its process step, and the root
## viewport's measured render time on the CPU and the GPU. fps is what it
## shows now, which the display can cap. `peaks` is the most the run has
## drawn and held so far (the stats handler's run_peaks), so a cost that
## jumped is seen without asking.
func _frame() -> Dictionary:
	var totals := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	for sample in _frames:
		for index in totals.size():
			totals[index] += sample[index]
	var count := maxi(_frames.size(), 1)
	var answer := {
		"fps": Engine.get_frames_per_second(),
		"frames": _frames.size(),
		"processMs": snappedf(totals[0] / count, 0.01),
		"physicsMs": snappedf(totals[1] / count, 0.01),
		"renderCpuMs": snappedf(totals[2] / count, 0.01),
		"renderGpuMs": snappedf(totals[3] / count, 0.01),
	}
	var stats: Object = _handlers.get("stats")
	if stats != null:
		answer["peaks"] = stats.run_peaks()
	return answer


## Times each frame by the engine's own signals: SceneTree.physics_frame
## (before each physics step), SceneTree.process_frame (before the process
## step) and RenderingServer.frame_pre_draw (after it, before drawing), so
## the time the swap waits for vsync is never counted. Only in a run with the
## agent's link; the render times need the root viewport measured.
func _time_frames() -> void:
	var tree := get_tree()
	tree.physics_frame.connect(_on_physics_frame)
	tree.process_frame.connect(_on_process_frame)
	RenderingServer.frame_pre_draw.connect(_on_frame_pre_draw)


func _on_physics_frame() -> void:
	if _physics_began_usec < 0:
		_physics_began_usec = Time.get_ticks_usec()


func _on_process_frame() -> void:
	_process_began_usec = Time.get_ticks_usec()
	_frame_physics_ms = 0.0
	if _physics_began_usec >= 0:
		_frame_physics_ms = (_process_began_usec - _physics_began_usec) / 1000.0
	_physics_began_usec = -1


func _on_frame_pre_draw() -> void:
	if _process_began_usec < 0:
		return
	var now := Time.get_ticks_usec()
	var viewport := get_viewport().get_viewport_rid()
	var sample := PackedFloat64Array([
		(now - _process_began_usec) / 1000.0,
		_frame_physics_ms,
		RenderingServer.viewport_get_measured_render_time_cpu(viewport),
		RenderingServer.viewport_get_measured_render_time_gpu(viewport),
	])
	if _frames.size() < FRAME_WINDOW:
		_frames.append(sample)
	else:
		_frames[_frame_slot] = sample
	_frame_slot = (_frame_slot + 1) % FRAME_WINDOW
	_process_began_usec = -1


func _send(frame: Dictionary) -> void:
	if _peer != null and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_peer.send_text(JSON.stringify(frame))
