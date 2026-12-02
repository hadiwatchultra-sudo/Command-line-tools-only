extends RefCounted

## The running game's live scene tree: which nodes it holds, any node's
## properties and script variables, read once or on every physics tick,
## changes made to them, and calls to their methods. A change lasts until the
## run ends; no scene or file is written.
##
## Paths start at /root, or at the current scene when relative. A list starts
## at the root by default, never at the loaded scene alone: a Stage world is
## mounted by an autoload beside the loaded scene, on the root.
##
## The app's own layers over the game (the Play shell, this line to the agent,
## the code applier, the Play view, the window sizing) are not the creator's
## game. They are known by where the app stages them and the name it gives
## them, never by an autoload key, and every answer leaves them out.

const TOPIC := "tree"
const Codec := preload("codec.gd")
const Condition := preload("condition.gd")
const Signals := preload("signals.gd")
const InputHandler := preload("input.gd")

const TREE_PROPERTY_LIMIT := 6
## The most Controls the UI listing gives, and the most of a Control's text.
const UI_LIMIT := 300
const UI_TEXT_LIMIT := 200
const APP_LAYER_FOLDER := "res://stage_generated/"
## `flockbay_play_` covers the Play shell, this agent and the Play view.
const APP_LAYER_PREFIXES: Array[String] = [
	"flockbay_play_",
	"flockbay_director_code_apply",
	"flockbay_preview_surface",
]
const SUMMARY_SKIPPED := ["position", "rotation", "scale", "transform", "global_position", "size", "visible", "velocity"]
## The most rows a sampled read answers with when the request names no bound;
## a read with more writes them all to a file instead.
const SAMPLE_ROWS_LIMIT := 600
## The longest a sampled read runs, in seconds of physics ticks.
const SAMPLE_SECONDS_LIMIT := 120.0
## Where a read too long for one answer writes its rows.
const SAMPLE_FOLDER := "res://.flockbay/samples"
const SAMPLE_SCHEMA := "flockbay.samples.v1"
## The most methods one read calls on every reading.
const SAMPLE_CALLS_LIMIT := 16
## Values an answer around the rows may hold besides them: the input's own
## fields, its picture and the moments it names.
const SAMPLE_ANSWER_RESERVE := 48
## The JSON values one moment of the game takes in an answer (the time
## handler's stamp: the object, seconds, tick, paused and scale), which the
## agent adds to every answer as `at`.
const STAMP_VALUES := 5
## The JSON values a listing's `shortened` takes: the object, count, node and
## property.
const SHORTENED_VALUES := 4
## How long a method that awaits is waited for when the request names no wait.
const CALL_WAIT_MS := 20000
## The most characters of Godot text a returned value too large for one
## answer is shown as.
const CALL_TEXT_LIMIT := 4000
## The most of a script's own methods a missing method's words name.
const NAMED_METHODS_LIMIT := 20
## The most viewports a press or the hover is followed into: windows embedded
## in the game's window and SubViewports shown by a SubViewportContainer.
const PRESS_DEPTH_LIMIT := 8
## The most connections one list of a control's `wired` names.
const WIRED_NAMED_LIMIT := 6
## The signals through which a press on a BaseButton reaches the game's code,
## besides gui_input, which every Control has.
const BUTTON_PRESS_SIGNALS := ["pressed", "button_down", "button_up", "toggled"]
## The signals through which the hover reaches the game's code.
const HOVER_SIGNALS := ["mouse_entered", "mouse_exited"]
## The virtual methods through which a script answers a press itself.
const BUTTON_PRESS_OVERRIDES := ["_pressed", "_toggled"]
const CONTROL_PRESS_OVERRIDE := "_gui_input"

## What one request has worked out about where a press goes, by viewport:
## each one's GUI roots in input order and its embedded windows in front-to-
## back order. Emptied as each request begins and ends, so it is never stale.
var _press_cache := {}

var _agent


func _init(agent) -> void:
	_agent = agent


func handle(verb: String, params: Dictionary) -> Variant:
	var result: Variant
	match verb:
		"list":
			result = list(params)
		"get":
			result = await get_properties(params)
		"set":
			result = set_properties(params)
		"call":
			result = await call_method(params)
		"ui":
			result = ui_list(params)
		_:
			return _agent.failure("unknown_method", "The running game's tree answers list, get, set, call and ui, not '%s'." % verb)
	if Codec.is_error(result):
		var body: Dictionary = Codec.error_body(result)
		return _agent.failure(str(body["code"]), str(body["message"]))
	return result


## Lists the nodes from `node` down, `depth` levels, in tree order, starting
## at the `offset`-th of them. A listing stops at `max_nodes`, or where the
## next node would take the reply past `answer_values` JSON values or nest it
## deeper than `answer_depth`, the most the line to the agent carries; it then
## says how many nodes it left out and the offset the rest starts at. A node
## too large to list whole on an empty page is listed without its properties,
## so every page moves on. Each property is shown short (Codec.brief); when
## any was, `shortened` says how many and names the first, which a read
## naming it returns whole.
func list(params: Dictionary) -> Variant:
	var asked := str(params.get("node", ""))
	var start: Variant = _find(asked)
	if Codec.is_error(start):
		return start
	var tree := _tree()
	var scene := tree.current_scene
	var nodes := []
	var reply := _with_found_as(asked, start, {
		"current_scene": str(scene.get_path()) if scene != null else "",
		"nodes": nodes,
		"paused": tree.paused,
	})
	var offset := maxi(0, int(params.get("offset", 0)))
	var state := {
		"max_depth": maxi(0, int(params.get("depth", 6))),
		"max_nodes": maxi(1, int(params.get("max_nodes", 300))),
		"offset": offset,
		"answer_values": int(params.get("answer_values", 0)),
		"answer_depth": int(params.get("answer_depth", 0)),
		# What the reply holds before its first node, counted with every field
		# it can still gain: more, offset, next_offset, full, shortened (an
		# object of three) and the moment the agent stamps it with.
		"values": Codec.json_size(reply)[0] + 4 + SHORTENED_VALUES + STAMP_VALUES,
		"index": 0,
		"more": 0,
		"next_offset": -1,
		"full": false,
		"shortened": {},
	}
	_walk(start, 0, nodes, state)
	reply["more"] = state["more"]
	if not (state["shortened"] as Dictionary).is_empty():
		reply["shortened"] = state["shortened"]
	if offset > 0:
		reply["offset"] = offset
	if state["next_offset"] >= 0:
		reply["next_offset"] = state["next_offset"]
		reply["full"] = state["full"]
	return reply


## Reads the properties asked for. A name the node does not have is reported
## beside the ones it does, with the names closest to it, rather than costing
## the whole read: only a read in which no name answers is refused. With a
## `sample` of {seconds, hz?} it reads them on physics ticks instead, and
## answers {samples} once the window has passed. With `until` (a condition,
## condition.gd) it waits for the condition and reads them on the tick or
## frame it first holds, the answer's `at` that moment and `until` what held.
## With `signals` ([{node, signal}], signals.gd) beside a sample or an until,
## every emission of those signals while it reads or waits comes back as
## `signals`.
func get_properties(params: Dictionary) -> Variant:
	var signals: Variant = null
	if params.get("signals") != null:
		if params.get("sample") == null and params.get("until") == null:
			return Codec.error("bad_request", "signals watches for as long as a read lasts: give it a sample or an until.")
		signals = Signals.new(_agent, self)
		var problem: String = signals.begin(params["signals"])
		if not problem.is_empty():
			signals.end()
			return Codec.error("bad_request", problem)
	var result: Variant
	if params.get("until") != null:
		if params.get("sample") != null:
			result = Codec.error("bad_request", "Pass until or sample, not both: until reads once, on the tick a condition first holds; sample reads on every tick for a while.")
		else:
			result = await read_until(params)
	elif params.get("sample") is Dictionary:
		var sample: Dictionary = (params["sample"] as Dictionary).duplicate()
		sample["node"] = params.get("node", "")
		sample["properties"] = params.get("properties")
		var begun: Variant = sample_begin(sample, Time.get_ticks_msec())
		if Codec.is_error(begun):
			result = begun
		else:
			var sampler: Sampler = begun
			if not sampler.done:
				await sampler.finished
			result = {"samples": sample_end(sampler)}
	else:
		result = read_once(str(params.get("node", "")), params.get("properties"))
	if signals != null:
		var heard: Dictionary = signals.end()
		if result is Dictionary and not Codec.is_error(result):
			result["signals"] = heard
	return result


## Waits for `until` and reads the node then: checked as the wait begins, then
## after the game's own _physics_process on every tick and its _process on
## every frame (Condition.Checker), and read in that same call, so the values
## are the tick's. A wait that runs out answers `condition_not_met` with the
## value it last read.
func read_until(params: Dictionary) -> Variant:
	var condition := Condition.new(self, _tree(), _agent.handler("time"))
	var problem := condition.take(params["until"], "until")
	if not problem.is_empty():
		condition.release()
		var parts := problem.split(": ", true, 1)
		return Codec.error(parts[0], parts[1] if parts.size() > 1 else problem)
	var started := Time.get_ticks_msec()
	var holds: Variant = condition.check()
	var already: bool = holds is bool and holds
	var checker: Node = null
	if not already:
		checker = Condition.Checker.new()
		_agent.add_child(checker)
	while not (holds is bool and holds):
		if Codec.is_error(holds):
			checker.queue_free()
			condition.release()
			return holds
		var waited := Time.get_ticks_msec() - started
		if waited >= condition.wait_ms:
			checker.queue_free()
			condition.release()
			var paused := " The game is paused, so it may not change: %s" % InputHandler.paused_words(_agent) if _tree().paused else ""
			return Codec.error("condition_not_met", "%s Nothing was read.%s" % [condition.not_met_words(waited), paused])
		await checker.checked
		holds = condition.check()
	var read: Variant = read_once(str(params.get("node", "")), params.get("properties"))
	if checker != null:
		checker.queue_free()
	condition.release()
	if Codec.is_error(read):
		return read
	read["until"] = condition.held(Time.get_ticks_msec() - started, already)
	var time: Object = _agent.handler("time")
	if time != null:
		read["at"] = time.stamp()
	return read


## Reads each of `entries` ({node, properties?}) now, as a single
## flockbay_game_get reads it, for a caller that reads on a frame of its own
## choosing (the frame a picture is of). A node or property that does not
## answer is said in its own entry, `{node, error: {code, message}}`, and
## costs none of the others.
func read_now(entries: Array) -> Array:
	var out := []
	for entry in entries:
		var asked := str(entry.get("node", "")) if entry is Dictionary else ""
		var read: Variant = read_once(asked, entry.get("properties") if entry is Dictionary else null)
		out.append({"node": asked, "error": Codec.error_body(read)} if Codec.is_error(read) else read)
	return out


## One read of one node: the properties `requested` names, each whole, or
## with none named its position, state and script variables, each shown short
## as a listing shows it (`shortened` then says how many were, and names the
## first). An error value when the node is not there or none of the names
## answers.
func read_once(asked: String, requested: Variant) -> Variant:
	var found: Variant = _find(asked)
	if Codec.is_error(found):
		return found
	var node: Node = found
	var scene := _tree().current_scene
	var result := _with_found_as(asked, node, {"path": str(node.get_path()), "type": Codec.type_name(node)})
	if requested is Array and not (requested as Array).is_empty():
		var values := {}
		var unknown := PackedStringArray()
		for name in requested:
			var resolved: Variant = Codec.resolve_property(node, str(name))
			if Codec.is_error(resolved):
				unknown.append(str(Codec.error_body(resolved)["message"]))
				continue
			values[str(name)] = Codec.property_to_json(node.get_indexed(Codec.property_path(str(name))), resolved["info"], scene)
		if values.is_empty():
			return Codec.error("unknown_property", "\n".join(unknown))
		result["properties"] = values
		if not unknown.is_empty():
			result["unknown"] = unknown
		return result
	var tally := {}
	result["summary"] = _summary(node, 1000, tally)
	var script: Script = node.get_script()
	if script != null:
		var variables := {}
		for property in script.get_script_property_list():
			if int(property["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
				var name := str(property["name"])
				variables[name] = _shown(Codec.brief(node.get(name), property, scene), name, tally)
		result["script_variables"] = variables
	if not tally.is_empty():
		result["shortened"] = tally
	return result


## Every value is converted before any is set, so one the node cannot take
## changes nothing.
func set_properties(params: Dictionary) -> Variant:
	var asked := str(params.get("node", ""))
	var found: Variant = _find(asked)
	if Codec.is_error(found):
		return found
	var node: Node = found
	var properties: Variant = params.get("properties", {})
	if not properties is Dictionary or (properties as Dictionary).is_empty():
		return Codec.error("bad_request", "Pass properties: an object of property names and values.")
	var scene := _tree().current_scene
	var changes := []
	var problems := PackedStringArray()
	for key in properties:
		var resolved: Variant = Codec.resolve_property(node, str(key))
		if Codec.is_error(resolved):
			problems.append(Codec.error_body(resolved)["message"])
			continue
		var value: Variant = Codec.from_json(properties[key], resolved["info"], scene)
		if Codec.is_error(value):
			problems.append(Codec.error_body(value)["message"])
			continue
		changes.append([str(key), value, resolved["info"]])
	if not problems.is_empty():
		return Codec.error("bad_value", "Nothing was changed.\n" + "\n".join(problems))
	var values := {}
	for change in changes:
		node.set_indexed(NodePath(change[0]), change[1])
		values[change[0]] = Codec.property_to_json(node.get_indexed(NodePath(change[0])), change[2], scene)
	return _with_found_as(asked, node, {"path": str(node.get_path()), "values": values})


## Starts reading `properties` of `node` on physics ticks, `hz` times a
## second (every tick by default, and at most) for `seconds`, and answers the
## Sampler, already reading, or an error value saying what is wrong. Rows
## count ms from `started_msec`, so a caller that plays input from that moment
## reads on the input's own clock. A name the node does not have is reported
## beside the ones it does, as a single read reports it. `calls` ([{node?,
## method, args?}]) are methods called on every reading, each result a column
## after the properties: a bone's pose, a camera's unproject_position; their
## arguments are converted once, as flockbay_game_call converts them, and the
## node defaults to the one read. The rows the answer carries stop at
## `answer_rows`, or where the next one would take the answer past
## `answer_values` JSON values or nest it deeper than `answer_depth`; a read
## with more keeps reading, writes every row to .flockbay/samples/<time>.json
## and answers the path with each numeric column's minimum, maximum and mean
## (a vector by its components, a transform by its origin's).
func sample_begin(params: Dictionary, started_msec: int) -> Variant:
	var asked := str(params.get("node", ""))
	var found: Variant = _find(asked)
	if Codec.is_error(found):
		return found
	var node: Node = found
	var calls: Variant = _sample_calls(params.get("calls"), asked, node)
	if Codec.is_error(calls):
		return calls
	var requested: Variant = params.get("properties")
	if requested == null:
		requested = []
	if not requested is Array or ((requested as Array).is_empty() and (calls as Array).is_empty()):
		return Codec.error("bad_request", "Name the properties to read on every tick, such as [\"global_position\", \"velocity\"], or calls to make on every tick, such as [{\"method\": \"get_bone_global_pose\", \"args\": [3]}].")
	var names := []
	var shown := PackedStringArray()
	var unknown := PackedStringArray()
	for name in requested:
		var resolved: Variant = Codec.resolve_property(node, str(name))
		if Codec.is_error(resolved):
			unknown.append(str(Codec.error_body(resolved)["message"]))
			continue
		names.append([str(name), resolved["info"]])
		shown.append(str(name))
	if names.is_empty() and (calls as Array).is_empty():
		return Codec.error("unknown_property", "\n".join(unknown))
	var tree := _tree()
	var ticks := maxi(1, Engine.physics_ticks_per_second)
	var asked_hz := int(params.get("hz", ticks))
	var hz := clampi(asked_hz, 1, ticks)
	var seconds := clampf(float(params.get("seconds", 1.0)), 1.0 / ticks, SAMPLE_SECONDS_LIMIT)
	var block := _with_found_as(asked, node, {
		"path": str(node.get_path()),
		"type": Codec.type_name(node),
		"properties": shown,
		"calls": (calls as Array).map(func(call: Dictionary) -> String: return call["label"]),
		"hz": hz,
		"ticks_per_second": ticks,
		"seconds": seconds,
	})
	if asked_hz != hz:
		block["asked_hz"] = asked_hz
	if tree.paused:
		block["paused"] = true
	if not unknown.is_empty():
		block["unknown"] = unknown
	var most_rows := int(params.get("answer_rows", 0))
	var most_values := int(params.get("answer_values", 0))
	var sampler := Sampler.new()
	sampler.target = node
	sampler.names = names
	sampler.calls = calls
	sampler.scene_root = tree.current_scene
	sampler.clock = _agent.handler("time")
	sampler.started_msec = started_msec
	sampler.every = float(ticks) / float(hz)
	sampler.total_ticks = maxi(1, ceili(seconds * ticks))
	sampler.most_rows = most_rows if most_rows > 0 else SAMPLE_ROWS_LIMIT
	# What the answer holds before its first row, counted with every field it
	# can still gain: rows, ended and ended_at_ms, the moments of its first and
	# last rows, and the answer around it.
	sampler.most_values = most_values - int(Codec.json_size(block)[0]) - 3 - 2 * STAMP_VALUES - SAMPLE_ANSWER_RESERVE if most_values > 0 else 0
	sampler.most_depth = int(params.get("answer_depth", 0))
	sampler.block = block
	_agent.add_child(sampler)
	return sampler


## The answer of a sampled read: its block with the rows taken, or, for a read
## with more than one answer carries, the file they were written to and each
## numeric column's minimum, maximum and mean. The Sampler is stopped if it
## still reads, and let go.
func sample_end(sampler: Sampler) -> Dictionary:
	sampler.stop("")
	var block: Dictionary = sampler.block
	if sampler.spilled:
		block["rows"] = []
		block["rows_total"] = sampler.rows.size()
		block["file"] = _write_samples(sampler)
		block["summary"] = sampler.summary()
	else:
		block["rows"] = sampler.rows
	sampler.queue_free()
	return block


## The methods a sampled read calls on every reading, each {node, method,
## args, label}, or an error value saying what is wrong with one.
func _sample_calls(given: Variant, asked: String, node: Node) -> Variant:
	if given == null:
		return []
	if not given is Array:
		return Codec.error("bad_request", "Pass calls as a list, such as [{\"method\": \"get_bone_global_pose\", \"args\": [3]}].")
	if (given as Array).size() > SAMPLE_CALLS_LIMIT:
		return Codec.error("bad_request", "A read calls at most %d methods on every tick." % SAMPLE_CALLS_LIMIT)
	var scene := _tree().current_scene
	var calls := []
	for entry in given:
		if not entry is Dictionary:
			return Codec.error("bad_request", "Each call is an object: {\"node\": \"Camera3D\", \"method\": \"unproject_position\", \"args\": [\"Vector3(0, 1, 0)\"]}.")
		var call_asked := str(entry.get("node", "")).strip_edges()
		var call_node: Node = node
		if not call_asked.is_empty():
			var call_found: Variant = _find(call_asked)
			if Codec.is_error(call_found):
				return call_found
			call_node = call_found
		var method := str(entry.get("method", "")).strip_edges()
		if method.is_empty():
			return Codec.error("bad_request", "Each call names its method, such as \"get_bone_global_pose\".")
		if not call_node.has_method(method):
			return Codec.error("method_not_found", _no_method_words(call_node, method))
		var args: Variant = entry.get("args", [])
		if args == null:
			args = []
		if not args is Array:
			return Codec.error("bad_request", "A call's args are a list in the method's order, such as [3].")
		var arguments: Variant = _call_arguments(_method_info(call_node, method), method, args, scene)
		if Codec.is_error(arguments):
			return arguments
		var label := "%s(%s)" % [method, ", ".join((args as Array).map(_argument_words))]
		if call_node != node:
			label = "%s.%s" % [call_asked, label]
		calls.append({"node": call_node, "method": method, "args": arguments, "label": label})
	return calls


## An argument as a call's column names it: text as it is, a whole number
## without a decimal point (JSON gives every number as a float).
static func _argument_words(arg: Variant) -> String:
	if arg is String:
		return arg
	if arg is float and is_equal_approx(arg, roundf(arg)) and absf(arg) < 1e15:
		return str(int(arg))
	return JSON.stringify(arg)


## Writes every row of a read too long for one answer, and answers where,
## relative to the game's folder, or why it could not.
func _write_samples(sampler: Sampler) -> Dictionary:
	var folder := ProjectSettings.globalize_path(SAMPLE_FOLDER)
	var made := DirAccess.make_dir_recursive_absolute(folder)
	if made != OK and not DirAccess.dir_exists_absolute(folder):
		return {"failed": "The folder %s could not be made (%s)." % [folder, error_string(made)]}
	var name := "%s-%03d.json" % [Time.get_datetime_string_from_system(false, false).replace(":", "-"), Time.get_ticks_msec() % 1000]
	var file := FileAccess.open(folder.path_join(name), FileAccess.WRITE)
	if file == null:
		return {"failed": "%s could not be written (%s)." % [folder.path_join(name), error_string(FileAccess.get_open_error())]}
	var columns: Array = ["ms", "tick"]
	columns.append_array(Array(sampler.block["properties"]))
	columns.append_array(sampler.block["calls"])
	file.store_string(JSON.stringify({
		"schemaVersion": SAMPLE_SCHEMA,
		"node": sampler.block.get("path", ""),
		"columns": columns,
		"from": sampler.block.get("from"),
		"to": sampler.block.get("to"),
		"rows": sampler.rows,
	}))
	file.close()
	return {"path": ".flockbay/samples/" + name, "rows": sampler.rows.size(), "columns": columns}


## Calls `method` on a node of the running game with `args`, in order, and
## answers what it returns. Each argument is converted to the type the method
## declares, as set converts a property's value; an untyped one reads Godot
## literals inside strings, and {"node": path} as that node. A method that
## awaits (a GDScriptFunctionState comes back) is awaited for up to `wait_ms`;
## one still running then carries on in the game, unread. What the method
## changes is the game's to keep, as with set.
##
## A resource the node holds is named after the node, as a NodePath names
## one: "Enemies:multimesh" is the MultiMesh of Enemies, and the method is
## called on it. That is how what lives in a resource and not in nodes is
## read: one instance of a MultiMesh, a point on a Curve, a shader parameter.
func call_method(params: Dictionary) -> Variant:
	var asked := str(params.get("node", ""))
	var held_at := ""
	var colon := asked.find(":")
	if colon > 0:
		held_at = asked.substr(colon + 1)
		asked = asked.substr(0, colon)
	var found: Variant = _find(asked)
	if Codec.is_error(found):
		return found
	var node: Node = found
	var method := str(params.get("method", "")).strip_edges()
	if method.is_empty():
		return Codec.error("bad_request", "Pass method: the name of a method of the node, such as \"take_damage\".")
	# What the method is called on, and what the answer names it as.
	var target: Object = node
	var target_path := str(node.get_path())
	if not held_at.is_empty():
		var held: Variant = node.get_indexed(NodePath(held_at))
		if not held is Object or not is_instance_valid(held):
			var holds := _resources_held(node)
			return Codec.error("not_found", "%s holds no object at '%s' to call a method on: it reads %s. %s" % [target_path, held_at, _type_of(held), "The resources it holds: %s." % ", ".join(holds) if not holds.is_empty() else "It holds no resource."])
		target = held
		target_path += ":" + held_at
		if not target.has_method(method):
			var its := PackedStringArray()
			for info in target.get_method_list():
				its.append(str(info["name"]))
			return Codec.error("method_not_found", "%s (%s) has no method '%s'.%s" % [target_path, Codec.type_name(target), method, Codec.suggest(method, its)])
	elif not node.has_method(method):
		return Codec.error("method_not_found", _no_method_words(node, method))
	var given: Variant = params.get("args", [])
	if given == null:
		given = []
	if not given is Array:
		return Codec.error("bad_request", "Pass args as a list in the method's order, such as [\"Vector3(1, 0, 2)\", false].")
	var scene := _tree().current_scene
	var info := _method_info(target, method)
	var arguments: Variant = _call_arguments(info, method, given, scene)
	if Codec.is_error(arguments):
		return arguments
	var reply := _with_found_as(asked, node, {"path": target_path, "method": method, "args": []})
	for argument in arguments:
		reply["args"].append(Codec.to_json(argument, scene))
	var wait_ms := maxi(0, int(params.get("wait_ms", CALL_WAIT_MS)))
	var started := Time.get_ticks_msec()
	# A typed Callable's callv answers a coroutine's GDScriptFunctionState as
	# its value, where an untyped call stops at it as a call made without
	# await; the state's `completed` carries what the method finally returns.
	var callable := Callable(target, method)
	var argv: Array = arguments
	var returned: Variant = callable.callv(argv)
	if returned is Object and is_instance_valid(returned) and (returned as Object).get_class() == "GDScriptFunctionState":
		var completion := Completion.new()
		(returned as Object).connect("completed", completion.take, CONNECT_ONE_SHOT)
		while not completion.done and Time.get_ticks_msec() - started < wait_ms:
			await _tree().process_frame
		var waited := Time.get_ticks_msec() - started
		if not completion.done:
			var words := "%s.%s is still running after %.1f s, so what it returns is not read; it carries on in the game. Ask again with a longer wait_seconds, or read what it changes with flockbay_game_get." % [reply["path"], method, waited / 1000.0]
			if _tree().paused:
				words += " The game is paused, which holds its timers and anything else that stops while paused."
			return Codec.error("still_running", words)
		returned = completion.value
		reply["awaited_ms"] = waited
	reply["returned_type"] = _type_of(returned)
	var value: Variant = Codec.to_json(returned, scene)
	var size: Array = Codec.json_size(value)
	var most_values := int(params.get("answer_values", 0))
	var most_depth := int(params.get("answer_depth", 0))
	var values_left: int = most_values - int(Codec.json_size(reply)[0]) - 3 - STAMP_VALUES
	if (most_values > 0 and int(size[0]) > values_left) or (most_depth > 0 and 1 + int(size[1]) > most_depth):
		var text := var_to_str(returned)
		value = text.left(CALL_TEXT_LIMIT) + ("…" if text.length() > CALL_TEXT_LIMIT else "")
		reply["returned_cut"] = true
	reply["returned"] = value
	return reply


## The method's description as the object lists it, script methods before
## the class's own; empty when it lists none by that name.
static func _method_info(object: Object, method: String) -> Dictionary:
	for info in object.get_method_list():
		if str(info["name"]) == method:
			return info
	return {}


## The arguments converted to the types the method declares, or an error
## value naming its signature and what is wrong. Nothing is called on a
## wrong argument.
func _call_arguments(info: Dictionary, method: String, given: Array, scene: Node) -> Variant:
	var declared: Array = info.get("args", [])
	var defaults: Array = info.get("default_args", [])
	var vararg := (int(info.get("flags", 0)) & METHOD_FLAG_VARARG) != 0
	var signature := _signature(method, info)
	if not info.is_empty():
		var required := declared.size() - defaults.size()
		if given.size() < required or (given.size() > declared.size() and not vararg):
			var wanted := "%d" % required if required == declared.size() else "%d to %d" % [required, declared.size()]
			if vararg:
				wanted = "at least %d" % required
			return Codec.error("bad_arguments", "%s takes %s arguments; got %d. Nothing was called." % [signature, wanted, given.size()])
	var out := []
	for i in given.size():
		var argument: Dictionary = declared[i] if i < declared.size() else {"name": "argument %d" % (i + 1), "type": TYPE_NIL}
		var label := str(argument.get("name", "argument %d" % (i + 1)))
		var value: Variant
		var raw: Variant = given[i]
		if int(argument.get("type", TYPE_NIL)) == TYPE_NIL and raw is Dictionary and (raw as Dictionary).size() == 1 and (raw as Dictionary).has("node"):
			value = Codec.node_reference(str(raw["node"]), scene, PackedStringArray(), label)
		else:
			value = Codec.from_json(raw, argument, scene)
		if Codec.is_error(value):
			return Codec.error("bad_value", "%s: %s Nothing was called." % [signature, Codec.error_body(value)["message"]])
		out.append(value)
	return out


## `name(arg: Type, other: Type = default) -> Type`, as the method declares it.
static func _signature(method: String, info: Dictionary) -> String:
	if info.is_empty():
		return method + "()"
	var declared: Array = info.get("args", [])
	var defaults: Array = info.get("default_args", [])
	var first_default := declared.size() - defaults.size()
	var parts := PackedStringArray()
	for i in declared.size():
		var argument: Dictionary = declared[i]
		var words := str(argument.get("name", "argument %d" % (i + 1)))
		var type := _declared_type(argument)
		if type != "":
			words += ": " + type
		if i >= first_default:
			words += " = " + var_to_str(defaults[i - first_default])
		parts.append(words)
	if int(info.get("flags", 0)) & METHOD_FLAG_VARARG:
		parts.append("...")
	var returns := _declared_type(info.get("return", {}))
	return "%s(%s)%s" % [method, ", ".join(parts), " -> " + returns if returns != "" else ""]


static func _declared_type(described: Dictionary) -> String:
	var type := int(described.get("type", TYPE_NIL))
	if type == TYPE_NIL:
		return ""
	if type == TYPE_OBJECT:
		var named := str(described.get("class_name", ""))
		return named if named != "" else "Object"
	return type_string(type)


## The type a value has, as a person would name it.
static func _type_of(value: Variant) -> String:
	if value is Object:
		return Codec.type_name(value) if is_instance_valid(value) else "freed Object"
	return type_string(typeof(value))


## Why a node has no such method: the closest names its script and class
## have, what its script defines, and the nodes of the game that do have it,
## such as a child that holds the script the method is on.
func _no_method_words(node: Node, method: String) -> String:
	var own := PackedStringArray()
	var script: Script = node.get_script()
	if script != null:
		for info in script.get_script_method_list():
			var name := str(info["name"])
			if not name.begins_with("_") and not own.has(name):
				own.append(name)
	var every := PackedStringArray()
	for info in node.get_method_list():
		every.append(str(info["name"]))
	var words := "%s (%s) has no method '%s'." % [str(node.get_path()), Codec.type_name(node), method]
	var close := Codec.suggest(method, own)
	words += close if close != "" else Codec.suggest(method, every)
	if not own.is_empty():
		words += " Its script defines %s%s." % [", ".join(own.slice(0, NAMED_METHODS_LIMIT)), " and %d more" % (own.size() - NAMED_METHODS_LIMIT) if own.size() > NAMED_METHODS_LIMIT else ""]
	var having := PackedStringArray()
	var pending: Array[Node] = [_tree().root]
	var walked := 0
	while not pending.is_empty() and walked < SEARCH_NODE_LIMIT and having.size() < NAMED_PATHS_LIMIT:
		var other: Node = pending.pop_back()
		walked += 1
		if is_app_layer(other):
			continue
		if other.has_method(method):
			having.append(str(other.get_path()))
		pending.append_array(other.get_children())
	if not having.is_empty():
		words += " Nodes that have it: %s." % ", ".join(having)
	# A resource the node holds that has it: what a MultiMesh, a mesh or a
	# material answers is asked of the resource, named after the node.
	var holding := PackedStringArray()
	for name in _resource_properties(node):
		var held: Object = node.get(name)
		if held.has_method(method):
			holding.append("its %s (%s), called with node \"%s:%s\"" % [name, Codec.type_name(held), str(node.get_path()), name])
	if not holding.is_empty():
		words += " It is a method of %s." % ", and of ".join(holding)
	return words


## The node's properties that hold an object that is not a node, stored or
## its script's own: a mesh, a material, a MultiMesh. NAMED_PATHS_LIMIT at
## most.
static func _resource_properties(node: Node) -> PackedStringArray:
	var names := PackedStringArray()
	for property in node.get_property_list():
		if names.size() >= NAMED_PATHS_LIMIT:
			break
		if int(property["type"]) != TYPE_OBJECT or (int(property["usage"]) & (PROPERTY_USAGE_STORAGE | PROPERTY_USAGE_SCRIPT_VARIABLE)) == 0:
			continue
		var held: Variant = node.get(str(property["name"]))
		if held is Object and is_instance_valid(held) and not held is Node:
			names.append(str(property["name"]))
	return names


## Each of those as `name (Class)`.
static func _resources_held(node: Node) -> PackedStringArray:
	var said := PackedStringArray()
	for name in _resource_properties(node):
		said.append("%s (%s)" % [name, Codec.type_name(node.get(name))])
	return said


## A reply that says which node a path that named no node outright was read
## as, so the agent sends that path next time.
func _with_found_as(asked: String, node: Node, reply: Dictionary) -> Dictionary:
	if _named_outright(asked) != node:
		reply["found_as"] = {"asked": asked, "path": str(node.get_path())}
	return reply


func _tree() -> SceneTree:
	return _agent.get_tree()


## Walks every node the listing covers, in tree order, numbering them as it
## goes so an offset names the same node on the next page. Nodes before the
## offset and after the page ends are counted, not described.
func _walk(node: Node, depth: int, out: Array, state: Dictionary) -> void:
	if is_app_layer(node):
		return
	var index: int = state["index"]
	state["index"] = index + 1
	var children := node.get_children()
	var below := depth < int(state["max_depth"])
	if index >= int(state["offset"]):
		if int(state["next_offset"]) >= 0:
			state["more"] += 1
		elif out.size() >= int(state["max_nodes"]):
			_stop_page(state, index, false)
		else:
			var entry := {"path": str(node.get_path()), "depth": depth, "type": Codec.type_name(node)}
			var script: Script = node.get_script()
			if script != null and script.resource_path != "":
				entry["script"] = script.resource_path
			var tally := {}
			var summary := _summary(node, TREE_PROPERTY_LIMIT, tally)
			if not summary.is_empty():
				entry["properties"] = summary
			if not below and not children.is_empty():
				entry["hidden_children"] = children.size()
			if _fits(entry, out.is_empty(), state):
				out.append(entry)
				if entry.has("properties") and not tally.is_empty():
					_count_shortened(state["shortened"], entry["path"], tally)
			else:
				_stop_page(state, index, true)
	if below:
		for child in children:
			_walk(child, depth + 1, out, state)


## The page ends at this node: it and every node after it are left for the
## next page, which starts at `index`. `full` when the line's limit ended it.
func _stop_page(state: Dictionary, index: int, full: bool) -> void:
	state["next_offset"] = index
	state["full"] = full
	state["more"] += 1


## Whether `entry` still fits in the reply, counting it in when it does. An
## entry sits two levels below the reply (the reply, its node list). On a page
## with nothing on it yet, an entry too large to fit whole goes without its
## properties, which flockbay_game_get reads one node at a time.
func _fits(entry: Dictionary, first: bool, state: Dictionary) -> bool:
	var most_values: int = state["answer_values"]
	var most_depth: int = state["answer_depth"]
	if most_values <= 0 or most_depth <= 0:
		return true
	var size: Array = Codec.json_size(entry)
	if int(state["values"]) + int(size[0]) > most_values or 2 + int(size[1]) > most_depth:
		if not first or not entry.has("properties"):
			return false
		entry.erase("properties")
		entry["properties_left_out"] = true
		size = Codec.json_size(entry)
		if int(state["values"]) + int(size[0]) > most_values:
			return false
	state["values"] = int(state["values"]) + int(size[0])
	return true


## A page's count of shortened values, with the node and property of the
## first, counting in one node's `tally`.
static func _count_shortened(page: Dictionary, path: String, tally: Dictionary) -> void:
	if page.is_empty():
		page["count"] = 0
		page["node"] = path
		page["property"] = tally["property"]
	page["count"] = int(page["count"]) + int(tally["count"])


## A value Codec.brief showed, counted in `tally` ({count, property}: how many
## were shortened and the first of them) when it was shortened.
static func _shown(brief: Array, name: String, tally: Dictionary) -> Variant:
	if brief[1]:
		if tally.is_empty():
			tally["count"] = 0
			tally["property"] = name
		tally["count"] = int(tally["count"]) + 1
	return brief[0]


## Where a node is and what it is doing: global position, size, visibility,
## velocity, then other properties that differ from their defaults, each as
## Codec.brief shows it and counted in `tally` when shortened.
func _summary(node: Node, limit: int, tally: Dictionary) -> Dictionary:
	var scene := _tree().current_scene
	var out := {}
	if node is Node2D:
		out["global_position"] = Codec.to_json((node as Node2D).global_position)
	elif node is Node3D:
		out["global_position"] = Codec.to_json((node as Node3D).global_position)
	elif node is Control:
		out["global_position"] = Codec.to_json((node as Control).global_position)
		out["size"] = Codec.to_json((node as Control).size)
	if node is CanvasItem and not (node as CanvasItem).is_visible_in_tree():
		out["visible"] = false
	elif node is Node3D and not (node as Node3D).is_visible_in_tree():
		out["visible"] = false
	for moving in ["velocity", "linear_velocity"]:
		var velocity: Variant = node.get(moving)
		if (velocity is Vector2 or velocity is Vector3) and not velocity.is_zero_approx():
			out[moving] = Codec.to_json(velocity)
	for entry in Codec.changed_entries(node):
		if out.size() >= limit:
			break
		var name: String = entry[0]
		if name in SUMMARY_SKIPPED or out.has(name):
			continue
		out[name] = _shown(Codec.brief(entry[1], entry[2], scene), name, tally)
	return out


## The node a path names: from the current scene or the root as written, else
## the one node of the game whose path ends the way it does. A model often
## sends "Player" for /root/Main/World/Player, or a path off by one parent;
## when exactly one node of the game fits, that is the node it meant. When
## none or several do, the refusal names the closest paths there are.
func _find(path: String) -> Variant:
	var node: Node = _named_outright(path)
	if node == null:
		var fits := _nodes_ending_like(path)
		if fits.size() == 1:
			node = fits[0]
		else:
			return Codec.error("not_found", _not_found_words(path, fits))
	var layer := node
	while layer != null:
		if is_app_layer(layer):
			return Codec.error("not_found", "'%s' is part of the Flockbay app's own layer over the game, not the game. flockbay_game_tree lists the game's nodes." % path)
		layer = layer.get_parent()
	return node


## The visible Controls of the running game under `under` (the whole game by
## default), the app's own layers left out, in tree order, UI_LIMIT at most:
## `{controls: [{path, class, text?, rect, disabled?, focused?, clickable,
## wired?, covered_by?, popup?, drawn_in?}], total, view, hovered?,
## at_point?}`. `rect` is [x, y, width, height] in the game's view, the pixels
## a picture at scale 1 has and a click's position takes. `hovered` is the
## Control the mouse is over now; `at_point` (given {x, y} and, or, the
## control asked about by node or text) says where a press there goes.
func ui_list(params: Dictionary) -> Variant:
	_press_cache.clear()
	var reply: Variant = _ui_reply(params)
	_press_cache.clear()
	return reply


func _ui_reply(params: Dictionary) -> Variant:
	var start: Node = _tree().root
	var asked := str(params.get("under", "")).strip_edges()
	if not asked.is_empty():
		var found: Variant = _find(asked)
		if Codec.is_error(found):
			return found
		start = found
	var at_point: Variant = null
	if params.get("at_point") != null:
		at_point = ui_at_point(params["at_point"])
		if Codec.is_error(at_point):
			return at_point
	var controls := ui_controls(start)
	var out := []
	for control in controls.slice(0, UI_LIMIT):
		out.append(ui_entry(control))
	var view: Vector2 = _agent.get_viewport().get_visible_rect().size
	var reply := {"controls": out, "total": controls.size(), "view": [view.x, view.y]}
	var hovered := _hovered()
	if hovered != null:
		reply["hovered"] = ui_brief(hovered)
	if at_point != null:
		reply["at_point"] = at_point
	return reply


## Every Control under `start` that is shown and has some of itself inside
## the game's view, the app's own layers left out. A control in an embedded
## window or a SubViewport is placed in the view first; one the view does not
## show is held to its own viewport's view. A run with no window has a view
## nobody sees (64 x 64 on 4.7.2), so there every shown control counts. A
## Window's internal children are walked too: a dialog's text and its OK and
## Cancel buttons are there.
func ui_controls(start: Node) -> Array:
	var out := []
	var view := Rect2(Vector2.ZERO, _agent.get_viewport().get_visible_rect().size)
	var windowless := DisplayServer.get_name() == "headless"
	var pending: Array = [start]
	while not pending.is_empty():
		var node: Node = pending.pop_front()
		if is_app_layer(node):
			continue
		if node is CanvasItem and not (node as CanvasItem).is_visible_in_tree():
			continue
		if node is Control:
			var shown: Variant = ui_view_rect(node)
			if shown != null:
				var rect: Rect2 = shown
				if rect.has_area() and (windowless or rect.intersects(view)):
					out.append(node)
			else:
				var own := ui_rect(node)
				if own.has_area() and own.intersects(Rect2(Vector2.ZERO, (node as Control).get_viewport().get_visible_rect().size)):
					out.append(node)
		var children := node.get_children(node is Window)
		for index in range(children.size() - 1, -1, -1):
			pending.push_front(children[index])
	return out


## A Control as the UI listing gives it. `wired` is on every BaseButton, and
## on any other control a press or the hover reaches code through
## (ui_wired). `covered_by` is on a control that takes the mouse and is a
## button or wired, when a press at its centre, where a click on it aims,
## goes elsewhere: it names what takes the press. `popup` names the window it
## is shown in when that is not the game's own. `drawn_in` names the viewport
## whose own pixels `rect` is in, for a control the game's view does not show.
func ui_entry(control: Control) -> Dictionary:
	var shown: Variant = ui_view_rect(control)
	var rect: Rect2 = shown if shown != null else ui_rect(control)
	var takes_mouse := Codec.mouse_filter(control) != Control.MOUSE_FILTER_IGNORE
	var entry := {
		"path": str(control.get_path()),
		"class": Codec.type_name(control),
		"rect": [roundi(rect.position.x), roundi(rect.position.y), roundi(rect.size.x), roundi(rect.size.y)],
		"clickable": takes_mouse,
	}
	if shown == null:
		entry["drawn_in"] = str(control.get_viewport().get_path())
	var text := ui_text(control)
	if not text.is_empty():
		entry["text"] = text.left(UI_TEXT_LIMIT)
	if control is BaseButton and (control as BaseButton).disabled:
		entry["disabled"] = true
	if control.has_focus():
		entry["focused"] = true
	var window := ui_popup(control)
	if window != null:
		entry["popup"] = _window_entry(window)
	var wired: Variant = ui_wired(control)
	if wired != null:
		entry["wired"] = wired
	if takes_mouse and shown != null and (control is BaseButton or wired != null):
		var target := _press_target(rect.get_center())
		if not _press_reaches(target, control):
			entry["covered_by"] = _press_taker(target)
	return entry


## A Control named short, as an answer points at one: path, class and the
## text it shows.
func ui_brief(control: Control) -> Dictionary:
	var brief := {"path": str(control.get_path()), "class": Codec.type_name(control)}
	var text := ui_text(control)
	if not text.is_empty():
		brief["text"] = text.left(80)
	return brief


## The Control the mouse is over now, as the engine last placed it: in the
## game's own window, else in the embedded window it is over, and through
## each SubViewportContainer into the SubViewport it shows. Null when the
## mouse is over none, or over one of the app's own layers.
func hovered_control() -> Control:
	_press_cache.clear()
	var hovered := _hovered()
	_press_cache.clear()
	return hovered


func _hovered() -> Control:
	var viewport: Viewport = _agent.get_viewport()
	var hovered: Control = null
	for _depth in PRESS_DEPTH_LIMIT:
		var here := Codec.hovered_control(viewport)
		if here == null and viewport.gui_embed_subwindows:
			for window in _embedded_windows(viewport):
				here = Codec.hovered_control(window as Window)
				if here != null:
					break
		if here == null:
			break
		hovered = here
		if not (here is SubViewportContainer):
			break
		var inner: Viewport = null
		for child in here.get_children():
			if child is SubViewport and Codec.hovered_control(child as SubViewport) != null:
				inner = child
				break
		if inner == null:
			break
		viewport = inner
	if hovered != null and _in_app_layer(hovered):
		return null
	return hovered


## The Control a left mouse press at `point` reaches first, by the engine's
## own routing (press_target); null when none does. `point` is in the game's
## view, the pixels a picture at scale 1 has and a click's position takes.
func control_at(point: Vector2) -> Control:
	return press_target(point).get("control")


## Where a left mouse press at `point` in the game's view goes, routed the way
## the engine routes one: first to the embedded windows in front of the game
## (the one under the point takes it, on its content, title bar or border),
## then, outside them all, to the window's own GUI, unless an exclusive
## window (a dialog) keeps every press from it; there the GUI roots are tried
## from the highest CanvasLayer layer down and from the last in the tree back,
## each from its last child back, skipping what is hidden, outside a parent
## that clips its contents, or ignores the mouse, and asking each control's
## _has_point; a SubViewportContainer hands the press on into its
## SubViewports. Draw order by z_index plays no part, as in the engine. The
## answer: `control`, whose gui_input gets the press first; `window`, the
## embedded window it lands in, with `frame` when on its title bar or border;
## `blocked_by`, the exclusive window that keeps it from the controls behind;
## `closes`, the open popups a press outside them closes, which does not stop
## the press. A script's _input that marks the press handled takes it before
## any of this, and a TextureButton's click mask is read as its whole rect.
func press_target(point: Vector2) -> Dictionary:
	_press_cache.clear()
	var target := _press_target(point)
	_press_cache.clear()
	return target


func _press_target(point: Vector2) -> Dictionary:
	return _press_into(_agent.get_viewport(), point, {}, 0)


func _press_into(viewport: Viewport, point: Vector2, target: Dictionary, depth: int) -> Dictionary:
	if viewport.gui_embed_subwindows:
		var windows := _embedded_windows(viewport)
		for item in windows:
			var window := item as Window
			var content := Rect2(Vector2(window.position), Vector2(window.size))
			if not _window_frame(window).has_point(point):
				continue
			target["window"] = window
			if not content.has_point(point):
				target["frame"] = true
				return target
			if window.gui_disable_input or depth >= PRESS_DEPTH_LIMIT:
				return target
			return _press_into(window, window.get_final_transform().affine_inverse() * (point - content.position), target, depth + 1)
		# Outside every window: the one with focus loses it to this one, and
		# each open popup closes as its parent window takes focus.
		var focused := windows.any(func(window: Window) -> bool: return window.has_focus())
		if focused:
			var closing := windows.filter(func(window: Window) -> bool: return window is Popup and window.popup_window)
			if not closing.is_empty():
				target["closes"] = closing
	if viewport is Window:
		var blocker := _exclusive_child(viewport as Window)
		if blocker != null:
			target["blocked_by"] = blocker
			return target
	var control := _gui_find(viewport, point)
	if control == null:
		return target
	target["control"] = control
	if control is SubViewportContainer and depth < PRESS_DEPTH_LIMIT:
		var container := control as SubViewportContainer
		var local := container.get_global_transform_with_canvas().affine_inverse() * point
		if container.stretch and container.stretch_shrink > 1:
			local /= float(container.stretch_shrink)
		for child in container.get_children():
			if child is SubViewport and not (child as SubViewport).gui_disable_input:
				var inner := _press_into(child, local, target.duplicate(), depth + 1)
				if inner.get("control") != control:
					return inner
	return target


## The Controls whose gui_input a press reaching `top` goes to, in order:
## `top`, then up through each parent that lets it pass (MOUSE_FILTER_PASS),
## to the first that stops it (MOUSE_FILTER_STOP) or is set top_level.
## Controls on the way that ignore the mouse are passed over.
static func press_receivers(top: Control) -> Array:
	var out := []
	var item: CanvasItem = top
	while item != null:
		if item is Control:
			var filter := Codec.mouse_filter(item as Control)
			if filter != Control.MOUSE_FILTER_IGNORE:
				out.append(item)
			if filter == Control.MOUSE_FILTER_STOP:
				break
		if item.top_level:
			break
		item = item.get_parent() as CanvasItem
	return out


## Whether a press routed to `target` reaches `control`'s gui_input.
static func _press_reaches(target: Dictionary, control: Control) -> bool:
	var top: Control = target.get("control")
	return top != null and press_receivers(top).has(control)


## What takes a press routed to `target`, short: the control (`{path, class,
## text?}`), else the window it lands in (`{path, class, frame?}`), else the
## exclusive window that keeps it (`{path, class, exclusive: true}`); empty
## when nothing takes it.
func _press_taker(target: Dictionary) -> Dictionary:
	if target.get("control") != null:
		return ui_brief(target["control"])
	if target.get("window") != null:
		var window: Window = target["window"]
		var taken := {"path": str(window.get_path()), "class": Codec.type_name(window)}
		if target.get("frame", false):
			taken["frame"] = true
		return taken
	if target.get("blocked_by") != null:
		var blocker: Window = target["blocked_by"]
		return {"path": str(blocker.get_path()), "class": Codec.type_name(blocker), "exclusive": true}
	return {}


## Where a left press at a point goes (press_target), and, for the control
## asked about by `node` or `text` (found as a click finds them), whether
## its gui_input gets it and, when not, why. With a control and no x and y,
## the point is the control's centre, where a click on it aims.
func ui_at_point(spec: Variant) -> Variant:
	var example := "{\"x\": 640, \"y\": 360}, {\"x\": 640, \"y\": 360, \"text\": \"Start\"} or {\"node\": \"Menu/Start\"}"
	if not (spec is Dictionary):
		return Codec.error("bad_request", "Pass at_point as an object, such as %s." % example)
	var asked_spec: Dictionary = spec
	if asked_spec.has("node") and asked_spec.has("text"):
		return Codec.error("bad_request", "at_point names the control asked about by node or by text, not both, such as %s." % example)
	if asked_spec.has("x") != asked_spec.has("y"):
		return Codec.error("bad_request", "at_point takes both x and y, in the game's view pixels, such as %s." % example)
	var asked: Control = null
	if asked_spec.has("node") or asked_spec.has("text"):
		var found: Variant = _at_point_control(asked_spec)
		if Codec.is_error(found):
			return found
		asked = found
	var point := Vector2.ZERO
	if asked_spec.has("x"):
		if not (asked_spec["x"] is float or asked_spec["x"] is int) or not (asked_spec["y"] is float or asked_spec["y"] is int):
			return Codec.error("bad_request", "at_point's x and y are numbers, in the game's view pixels, such as %s." % example)
		point = Vector2(float(asked_spec["x"]), float(asked_spec["y"]))
	elif asked != null:
		var shown: Variant = ui_view_rect(asked)
		if shown == null:
			return Codec.error("not_on_screen", "%s is drawn in %s, which the game's view does not show, so no press in the view reaches it. Give at_point an x and y to ask about a point." % [str(asked.get_path()), str(asked.get_viewport().get_path())])
		point = (shown as Rect2).get_center()
	else:
		return Codec.error("bad_request", "Pass at_point's x and y, the control asked about, or both, such as %s." % example)
	var target := _press_target(point)
	var answer := {"point": [roundi(point.x), roundi(point.y)]}
	var top: Control = target.get("control")
	if top != null:
		var chain := press_receivers(top)
		answer["goes_to"] = chain.map(func(control: Control) -> Dictionary: return ui_brief(control))
		if Codec.mouse_filter(chain.back() as Control) != Control.MOUSE_FILTER_STOP:
			answer["passes_on"] = true
	if target.get("window") != null:
		var landed := _window_entry(target["window"])
		if target.get("frame", false):
			landed["frame"] = true
		answer["window"] = landed
	if target.get("blocked_by") != null:
		answer["blocked_by"] = _window_entry(target["blocked_by"])
	if target.get("closes") != null:
		answer["closes"] = (target["closes"] as Array).map(func(window: Window) -> Dictionary: return _window_entry(window))
	if asked != null:
		var about := ui_brief(asked)
		var gets_it := _press_reaches(target, asked)
		about["gets_it"] = gets_it
		if not gets_it:
			about["why"] = _miss_words(asked, point, target)
		elif asked is BaseButton and (asked as BaseButton).disabled:
			about["disabled"] = true
		var window := ui_popup(asked)
		if window != null:
			about["popup"] = _window_entry(window)
		answer["asked"] = about
	return answer


## The Control at_point asks about, found as a click finds its target: by
## node path (exactly, else the one node whose path ends that way), or by the
## text it shows. An error value when none, several or a node that is not a
## Control.
func _at_point_control(spec: Dictionary) -> Variant:
	if spec.has("text"):
		var wanted := str(spec["text"])
		var matches := ui_find_by_text(wanted)
		if matches.is_empty():
			return Codec.error("not_found", "No Control showing in the running game shows \"%s\". flockbay_game_ui lists the controls showing." % wanted)
		if matches.size() > 1:
			var named := PackedStringArray()
			for control in matches.slice(0, NAMED_PATHS_LIMIT):
				named.append("%s (\"%s\")" % [str((control as Control).get_path()), ui_text(control).left(40)])
			return Codec.error("ambiguous", "%d controls show \"%s\": %s. Ask about one by its node." % [matches.size(), wanted, ", ".join(named)])
		return matches[0]
	var path := str(spec["node"])
	var node: Variant = node_named(path)
	if node == null:
		node = _find(path)
		if Codec.is_error(node):
			return node
	if not (node is Control):
		return Codec.error("bad_request", "%s is a %s, not a Control; at_point answers for the game's UI. A press on a 2D or 3D node goes through physics picking, not the GUI." % [str((node as Node).get_path()), Codec.type_name(node)])
	return node


## Why a press at `point`, routed to `target`, does not reach `control`.
func _miss_words(control: Control, point: Vector2, target: Dictionary) -> String:
	var window := ui_popup(control)
	if window != null and not window.visible:
		return "its window %s is hidden" % str(window.get_path())
	if not control.is_visible_in_tree():
		return "it is hidden"
	if control.mouse_filter == Control.MOUSE_FILTER_IGNORE:
		return "it ignores the mouse (mouse_filter is Ignore)"
	if Codec.mouse_filter(control) == Control.MOUSE_FILTER_IGNORE:
		return "a parent's mouse_behavior_recursive turns the mouse off for it"
	var shown: Variant = ui_view_rect(control)
	if shown != null and not (shown as Rect2).has_point(point):
		var rect: Rect2 = shown
		return "the point is outside it: it is at %d, %d, %d, %d" % [roundi(rect.position.x), roundi(rect.position.y), roundi(rect.size.x), roundi(rect.size.y)]
	if target.get("blocked_by") != null:
		return "the exclusive window %s (%s) is open, which keeps every press from the Controls outside it" % [str((target["blocked_by"] as Window).get_path()), Codec.type_name(target["blocked_by"])]
	if target.get("frame", false):
		return "the press lands on the title bar or border of %s, in front of it" % str((target["window"] as Window).get_path())
	var top: Control = target.get("control")
	if top != null:
		return "%s (%s) takes the press there first, and %s" % [str(top.get_path()), Codec.type_name(top), "stops it" if Codec.mouse_filter(top) == Control.MOUSE_FILTER_STOP else "the press passes up from it without reaching it"]
	if target.get("window") != null:
		return "the window %s is in front of it there" % str((target["window"] as Window).get_path())
	return "no Control takes a press there: a parent that clips its contents, or its own _has_point, leaves that point out"


## The GUI roots of `viewport` in the order the engine tries them for a
## press, front first: the highest CanvasLayer layer first, and within a
## layer the last in the tree first. A root is a shown Control with no
## Control above it before the next node that is not a CanvasItem (a
## CanvasLayer, a plain Node, the viewport), or one set top_level. Nodes of
## another viewport and the app's own layers are left out.
func _gui_roots(viewport: Viewport) -> Array:
	var key := "roots %d" % viewport.get_instance_id()
	if _press_cache.has(key):
		return _press_cache[key]
	var found := []
	var pending: Array[Node] = [viewport]
	var walked := 0
	while not pending.is_empty() and walked < SEARCH_NODE_LIMIT:
		var node: Node = pending.pop_back()
		walked += 1
		if node != viewport and node is Viewport:
			continue
		if is_app_layer(node):
			continue
		if node is CanvasItem and not (node as CanvasItem).visible:
			continue
		if node is Control and (node as Control).is_visible_in_tree() and _is_gui_root(node):
			var layer := Codec.canvas_layer_node(node as Control)
			found.append([layer.layer if layer != null else 0, found.size(), node])
		var children := node.get_children(true)
		for index in range(children.size() - 1, -1, -1):
			pending.append(children[index])
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0] or (a[0] == b[0] and a[1] > b[1]))
	var roots := found.map(func(entry: Array) -> Control: return entry[2])
	_press_cache[key] = roots
	return roots


static func _is_gui_root(control: Control) -> bool:
	var item: Node = control
	while not (item as CanvasItem).top_level:
		var parent := item.get_parent()
		if parent is Control:
			return false
		if not (parent is CanvasItem):
			return true
		item = parent
	return true


## The Control of `viewport`'s GUI a press at `point` (in that viewport's
## own pixels) reaches first; null when none.
func _gui_find(viewport: Viewport, point: Vector2) -> Control:
	for root in _gui_roots(viewport):
		var found := _gui_find_at(root, point)
		if found != null:
			return found
	return null


## The deepest Control under `item` that takes a press at `point`, trying
## children from the last back (internal children too, as the engine does):
## a control that clips its contents is only looked into where the point is
## inside it.
func _gui_find_at(item: CanvasItem, point: Vector2) -> Control:
	if not item.visible:
		return null
	var placed := item.get_global_transform_with_canvas()
	if is_zero_approx(placed.determinant()):
		return null
	var local := placed.affine_inverse() * point
	var control := item as Control
	if control == null or not control.is_clipping_contents() or _has_point(control, local):
		for index in range(item.get_child_count(true) - 1, -1, -1):
			var child := item.get_child(index, true) as CanvasItem
			if child == null or child.top_level or is_app_layer(child):
				continue
			var found := _gui_find_at(child, point)
			if found != null:
				return found
	if control == null or Codec.mouse_filter(control) == Control.MOUSE_FILTER_IGNORE:
		return null
	return control if _has_point(control, local) else null


## Whether a point in the control's own pixels is inside it: its script's
## _has_point when it has one, else its rect.
static func _has_point(control: Control, local: Vector2) -> bool:
	if control.has_method("_has_point"):
		return bool(control.call("_has_point", local))
	return Rect2(Vector2.ZERO, control.size).has_point(local)


## Every Window of the game that is showing, its own window left out, in
## tree order.
func _showing_windows() -> Array:
	if _press_cache.has("windows"):
		return _press_cache["windows"]
	var root: Viewport = _agent.get_viewport()
	var found := []
	var pending: Array[Node] = [root]
	var walked := 0
	while not pending.is_empty() and walked < SEARCH_NODE_LIMIT:
		var node: Node = pending.pop_back()
		walked += 1
		if is_app_layer(node):
			continue
		if node != root and node is Window and (node as Window).visible:
			found.append(node)
		var children := node.get_children(true)
		for index in range(children.size() - 1, -1, -1):
			pending.append(children[index])
	_press_cache["windows"] = found
	return found


## The windows embedded in `viewport` that are showing, front first. The
## engine's own stacking is not readable from a script, so this orders them
## the way it stacks them: a window set always on top first, then the one
## with focus, then the last in the tree.
func _embedded_windows(viewport: Viewport) -> Array:
	var key := "embedded %d" % viewport.get_instance_id()
	if _press_cache.has(key):
		return _press_cache[key]
	var found := []
	for item in _showing_windows():
		var window := item as Window
		if window.is_embedded() and _embedder(window) == viewport:
			found.append([int(window.always_on_top), int(window.has_focus()), found.size(), window])
	found.sort_custom(func(a: Array, b: Array) -> bool:
		for i in 3:
			if a[i] != b[i]:
				return a[i] > b[i]
		return false)
	var windows := found.map(func(entry: Array) -> Window: return entry[3])
	_press_cache[key] = windows
	return windows


## The viewport a window is embedded in: the nearest viewport above it that
## embeds subwindows.
static func _embedder(window: Window) -> Viewport:
	var parent := window.get_parent()
	var viewport: Viewport = parent.get_viewport() if parent != null else null
	while viewport != null:
		if viewport.gui_embed_subwindows:
			return viewport
		var above := viewport.get_parent()
		viewport = above.get_viewport() if above != null else null
	return null


## Where an embedded window takes a press in its embedder: its content, and
## when it has a border, its title bar and, when resizable, its resize
## margin round it.
static func _window_frame(window: Window) -> Rect2:
	var rect := Rect2(Vector2(window.position), Vector2(window.size))
	if window.borderless:
		return rect
	var title := float(window.get_theme_constant("title_height"))
	rect.position.y -= title
	rect.size.y += title
	if not window.unresizable:
		var margin := float(window.get_theme_constant("resize_margin"))
		rect = rect.grow(margin)
	return rect


## The showing exclusive window that keeps presses from `window`'s own
## controls: one set exclusive and transient whose nearest window above it is
## `window`. Null when none.
func _exclusive_child(window: Window) -> Window:
	for item in _showing_windows():
		var child := item as Window
		if child.exclusive and child.transient and _window_above(child) == window:
			return child
	return null


## The nearest Window above a node, the game's own window at the top.
static func _window_above(node: Node) -> Window:
	var parent := node.get_parent()
	var viewport: Viewport = parent.get_viewport() if parent != null else null
	while viewport != null and not (viewport is Window):
		var above := viewport.get_parent()
		viewport = above.get_viewport() if above != null else null
	return viewport as Window


## The window a Control is shown in when that is not the game's own: the
## nearest Window above it (a Popup, a dialog), through any SubViewport it is
## in. Null for a control of the game's own window.
func ui_popup(control: Control) -> Window:
	var root: Viewport = _agent.get_viewport()
	var viewport := control.get_viewport()
	while viewport != null and viewport != root:
		if viewport is Window:
			return viewport
		var above := viewport.get_parent()
		viewport = above.get_viewport() if above != null else null
	return null


## A window as an answer names it: path, class, whether it is showing, and
## `embedded: false` for one the OS shows as a window of its own, outside the
## game's view.
static func _window_entry(window: Window) -> Dictionary:
	var entry := {"path": str(window.get_path()), "class": Codec.type_name(window), "visible": window.visible}
	if not window.is_embedded():
		entry["embedded"] = false
	return entry


## What a press on a Control, or the hover, reaches in the game's code. `to`:
## each connection of a press signal, as "signal -> target.method" (a
## BaseButton's pressed, button_down, button_up and toggled, its
## ButtonGroup's pressed, and gui_input on any Control). `script`: the press
## methods its script defines (_pressed and _toggled on a BaseButton,
## _gui_input on any Control). `opens`: what the button's own class does on a
## press (its own popup, its uri). `toggle`: a toggle_mode button, whose
## state code can read later. `hover`: each connection of mouse_entered and
## mouse_exited. `more`: connections past WIRED_NAMED_LIMIT in a list.
## Connections the agent or the Flockbay app made are left out. A BaseButton
## a press reaches no code through has `nothing: true`; any other Control
## with none of these answers null, and so does one that ignores the mouse.
func ui_wired(control: Control) -> Variant:
	var button := control as BaseButton
	if button == null and Codec.mouse_filter(control) == Control.MOUSE_FILTER_IGNORE:
		return null
	var wired := {}
	var more := 0
	var signals: Array = BUTTON_PRESS_SIGNALS.duplicate() if button != null else []
	signals.append("gui_input")
	var to := PackedStringArray()
	for name in signals:
		more += _connections_into(control, name, name, to)
	if button != null and button.button_group != null:
		more += _connections_into(button.button_group, "pressed", "button_group.pressed", to)
	if not to.is_empty():
		wired["to"] = to
	var overrides := PackedStringArray()
	var wanted: Array = BUTTON_PRESS_OVERRIDES.duplicate() if button != null else []
	wanted.append(CONTROL_PRESS_OVERRIDE)
	var script: Script = control.get_script()
	while script != null:
		for info in script.get_script_method_list():
			var method := str(info["name"])
			if method in wanted and not overrides.has(method):
				overrides.append(method)
		script = script.get_base_script()
	if not overrides.is_empty():
		wired["script"] = overrides
	if button != null:
		for child in control.get_children(true):
			if child is Window:
				wired["opens"] = "its own %s" % Codec.type_name(child)
				break
		if "uri" in control and not str(control.get("uri")).is_empty():
			wired["opens"] = "its uri %s" % str(control.get("uri"))
		if button.toggle_mode:
			wired["toggle"] = true
	var hover := PackedStringArray()
	for name in HOVER_SIGNALS:
		more += _connections_into(control, name, name, hover)
	if not hover.is_empty():
		wired["hover"] = hover
	if more > 0:
		wired["more"] = more
	if button != null and not (wired.has("to") or wired.has("script") or wired.has("opens") or wired.has("toggle")):
		wired["nothing"] = true
	return wired if not wired.is_empty() else null


## Appends `object`'s connections of `signal_name` the game made, as "label
## -> target.method", to `out` while it holds fewer than WIRED_NAMED_LIMIT,
## and answers how many it left out for that.
func _connections_into(object: Object, signal_name: String, label: String, out: PackedStringArray) -> int:
	if not object.has_signal(signal_name):
		return 0
	var left := 0
	for connection in object.get_signal_connection_list(signal_name):
		var callable: Callable = connection["callable"]
		if not callable.is_valid() or _is_own_callable(callable):
			continue
		if out.size() >= WIRED_NAMED_LIMIT:
			left += 1
			continue
		out.append("%s -> %s" % [label, _callable_words(callable)])
	return left


## A connection's target as "path.method", or "Class.method" for an object
## that is not a node in the tree.
static func _callable_words(callable: Callable) -> String:
	var target: Object = callable.get_object()
	var who := "?"
	if target is Node and (target as Node).is_inside_tree():
		who = str((target as Node).get_path())
	elif target != null:
		who = Codec.type_name(target)
	return "%s.%s" % [who, str(callable.get_method())]


## Whether a connection is the agent's or the Flockbay app's own: its target
## is one of the app's layers, or below one, or holds one of the app's scripts.
static func _is_own_callable(callable: Callable) -> bool:
	var target: Object = callable.get_object()
	if target == null:
		return false
	if target is Node:
		return _in_app_layer(target)
	var script: Variant = target.get_script()
	return script is Script and _is_app_file((script as Script).resource_path)


static func _in_app_layer(node: Node) -> bool:
	var layer := node
	while layer != null:
		if is_app_layer(layer):
			return true
		layer = layer.get_parent()
	return false


## Where a Control is drawn in the game's view, placed out of each embedded
## window and SubViewport it is in (to_view); null for one in a viewport the
## view does not show.
func ui_view_rect(control: Control) -> Variant:
	var own := ui_rect(control)
	var viewport := control.get_viewport()
	if viewport == _agent.get_viewport():
		return own
	var corners := [own.position, Vector2(own.end.x, own.position.y), own.end, Vector2(own.position.x, own.end.y)]
	var box: Variant = null
	for corner in corners:
		var at: Variant = to_view(viewport, corner)
		if at == null:
			return null
		box = Rect2(at, Vector2.ZERO) if box == null else (box as Rect2).expand(at)
	return box


## A point of `viewport`, in its own pixels, in the game's own view: out of
## each embedded window by its position and content scale, and out of each
## SubViewport through the SubViewportContainer that shows it, scaled when
## the container stretches it. Null for a viewport the view does not show (a
## window the OS shows on its own, a SubViewport drawn as a texture).
func to_view(viewport: Viewport, point: Vector2) -> Variant:
	var root: Viewport = _agent.get_viewport()
	var at := point
	var view := viewport
	for _depth in PRESS_DEPTH_LIMIT:
		if view == root:
			return at
		if view is Window:
			var window := view as Window
			if not window.is_embedded():
				return null
			at = Vector2(window.position) + window.get_final_transform() * at
			view = _embedder(window)
		elif view is SubViewport:
			var container := view.get_parent() as SubViewportContainer
			var size := Vector2((view as SubViewport).size)
			if container == null or size.x <= 0.0 or size.y <= 0.0:
				return null
			var scale := container.size / size if container.stretch else Vector2.ONE
			at = container.get_global_transform_with_canvas() * (at * scale)
			view = container.get_viewport()
		else:
			return null
		if view == null:
			return null
	return at if view == root else null


## The text a Control shows, as a person reads it: a button's, a label's, a
## line edit's (or its placeholder), a rich text label's without its markup.
static func ui_text(control: Control) -> String:
	if control is RichTextLabel:
		return (control as RichTextLabel).get_parsed_text().strip_edges()
	if control is LineEdit:
		var line := control as LineEdit
		return line.text if not line.text.is_empty() else line.placeholder_text
	if control is TextEdit:
		return (control as TextEdit).text.strip_edges()
	if "text" in control and control.get("text") is String:
		return str(control.get("text")).strip_edges()
	return ""


## Where a Control is drawn in the game's view: its rect through every canvas
## transform above it (CanvasLayers, the viewport's own), the box round its
## corners when it is turned.
static func ui_rect(control: Control) -> Rect2:
	var placed := control.get_global_transform_with_canvas()
	var size := control.size
	var corners := [placed * Vector2.ZERO, placed * Vector2(size.x, 0), placed * size, placed * Vector2(0, size.y)]
	var box := Rect2(corners[0], Vector2.ZERO)
	for corner in corners:
		box = box.expand(corner)
	return box


## The Controls a click by text means: those whose text is exactly it, else
## those whose text holds it, ignoring case. Of several, the buttons alone
## when some are buttons, since a click is for one.
func ui_find_by_text(wanted: String) -> Array:
	var controls := ui_controls(_tree().root)
	var exact := []
	var holding := []
	var needle := wanted.strip_edges().to_lower()
	for control in controls:
		var text := ui_text(control)
		if text.is_empty():
			continue
		if text == wanted.strip_edges():
			exact.append(control)
		elif text.to_lower().contains(needle):
			holding.append(control)
	var found := exact if not exact.is_empty() else holding
	if found.size() > 1:
		var buttons := found.filter(func(control: Control) -> bool: return control is BaseButton)
		if not buttons.is_empty():
			found = buttons
	return found


## The node `path` names, as every read here finds it: from the current scene
## or the root, else the one node of the game whose path ends that way. The
## node, or an error value that names the paths it could have meant.
func resolve_node(path: String) -> Variant:
	return _find(path)


## The node `path` names outright, with no search: null when none is there,
## or when it is part of the app's own layer. Cheap enough for a check made on
## every frame.
func node_named(path: String) -> Node:
	var node := _named_outright(path)
	var layer := node
	while layer != null:
		if is_app_layer(layer):
			return null
		layer = layer.get_parent()
	return node


func _named_outright(path: String) -> Node:
	var wanted := path.strip_edges()
	var tree := _tree()
	var node: Node = null
	if wanted in ["", "/", "/root"]:
		node = tree.root
	elif wanted.begins_with("/"):
		node = tree.root.get_node_or_null(NodePath(wanted))
	else:
		var scene := tree.current_scene
		if scene != null:
			node = scene if wanted in [".", str(scene.name)] else scene.get_node_or_null(NodePath(wanted))
			if node == null and wanted.begins_with(str(scene.name) + "/"):
				node = scene.get_node_or_null(NodePath(wanted.substr(str(scene.name).length() + 1)))
		if node == null:
			node = tree.root.get_node_or_null(NodePath(wanted))
	return node


## The most nodes walked looking for one a path could mean.
const SEARCH_NODE_LIMIT := 20000
## The most paths a refusal names.
const NAMED_PATHS_LIMIT := 8


## Every node of the game (the app's own layers left out) whose path ends with
## the segments `path` names, compared without case. A path from the root is
## compared by what follows /root.
func _nodes_ending_like(path: String) -> Array[Node]:
	var segments := PackedStringArray()
	for segment in path.strip_edges().trim_prefix("/root/").trim_prefix("/").split("/"):
		if segment != "" and segment != ".":
			segments.append(segment.to_lower())
	var fits: Array[Node] = []
	if segments.is_empty():
		return fits
	var tail := "/" + "/".join(segments)
	var pending: Array[Node] = [_tree().root]
	var walked := 0
	while not pending.is_empty() and walked < SEARCH_NODE_LIMIT:
		var node: Node = pending.pop_back()
		walked += 1
		if is_app_layer(node):
			continue
		if str(node.get_path()).to_lower().ends_with(tail):
			fits.append(node)
		pending.append_array(node.get_children())
	return fits


## Why `path` named no node, with the paths it could have meant: the nodes
## whose paths end the way it does when there are several, else the nodes
## whose names are closest to its last segment, and the children of the
## deepest node the path does reach.
func _not_found_words(path: String, fits: Array[Node]) -> String:
	var words := "The running game has no node at '%s'." % path
	if fits.size() > 1:
		var named := PackedStringArray()
		for node in fits.slice(0, NAMED_PATHS_LIMIT):
			named.append(str(node.get_path()))
		return "%s %d nodes end that way; send one of their paths: %s." % [words, fits.size(), ", ".join(named)]
	var leaf := path.strip_edges().get_file()
	var paths := {}
	var names := PackedStringArray()
	var pending: Array[Node] = [_tree().root]
	var walked := 0
	while not pending.is_empty() and walked < SEARCH_NODE_LIMIT:
		var node: Node = pending.pop_back()
		walked += 1
		if is_app_layer(node):
			continue
		var name := str(node.name)
		if not paths.has(name):
			paths[name] = str(node.get_path())
			names.append(name)
		pending.append_array(node.get_children())
	var close := Codec.suggest(leaf, names)
	if close != "":
		var closest := PackedStringArray()
		for name in close.trim_prefix(" Did you mean: ").trim_suffix("?").split(", "):
			closest.append(str(paths.get(name, name)))
		words += " Closest: %s." % ", ".join(closest)
	var reached := _deepest_reached(path)
	var children := PackedStringArray()
	for child in reached.get_children():
		if not is_app_layer(child) and children.size() < NAMED_PATHS_LIMIT:
			children.append(str(child.name))
	if not children.is_empty():
		words += " %s holds %s." % [str(reached.get_path()), ", ".join(children)]
	return words + " flockbay_game_tree lists every node."


## The deepest node the start of `path` does reach, from the current scene or
## the root.
func _deepest_reached(path: String) -> Node:
	var tree := _tree()
	var wanted := path.strip_edges()
	var node: Node = tree.root if wanted.begins_with("/") or tree.current_scene == null else tree.current_scene
	for segment in wanted.trim_prefix("/root/").trim_prefix("/").split("/"):
		if segment == "" or segment == ".":
			continue
		var next := node.get_node_or_null(NodePath(segment))
		if next == null:
			break
		node = next
	return node


## Whether this node is one of the app's own layers: its script, or the scene
## it was made from, is one the app stages under its own name.
static func is_app_layer(node: Node) -> bool:
	var script: Script = node.get_script()
	if script != null and _is_app_file(script.resource_path):
		return true
	return _is_app_file(node.scene_file_path)


## A file the app stages under its own name, or one in a folder it stages
## that way (the agent's handlers in flockbay_play_agent/).
static func _is_app_file(path: String) -> bool:
	if not path.begins_with(APP_LAYER_FOLDER):
		return false
	var file := path.get_file()
	var folder := path.substr(APP_LAYER_FOLDER.length()).get_slice("/", 0)
	for prefix in APP_LAYER_PREFIXES:
		if file.begins_with(prefix) or folder.begins_with(prefix):
			return true
	return false


## What a coroutine finally returned, once its `completed` has said.
class Completion:
	extends RefCounted

	var done := false
	var value: Variant = null

	func take(returned: Variant) -> void:
		done = true
		value = returned


## Reads one node's properties on physics ticks: a reading every `every`
## ticks for `total_ticks` ticks, each row `[ms, tick, value…]`. It is
## processed last in every tick, by priority, so a row holds what the game's
## own _physics_process made of that tick, and it keeps reading while the game
## is paused. It stops early when the next row would not fit the answer, or
## when the node leaves the tree, and says which in its block. The block
## names the moment of the game its first row was read at (`from`) and its
## last (`to`), on the time handler's clock; the time handler's tick counter
## shares this priority and entered the tree first, so Godot runs it first
## (equal priorities run in tree order) and a row's moment has its tick.
class Sampler:
	extends Node

	signal finished

	## Above every priority a game gives its own nodes.
	const LAST_PRIORITY := 2147483647

	var target: Node
	var names: Array = []
	## Methods called on every reading, each {node, method, args, label}.
	var calls: Array = []
	var scene_root: Node
	## The time handler, whose stamp is a row's moment; null when not staged.
	var clock: Object = null
	var started_msec := 0
	var every := 1.0
	var total_ticks := 1
	var most_rows := 1
	var most_values := 0
	var most_depth := 0
	var block := {}
	var rows := []
	var done := false
	## Past what one answer carries: every row is kept for the file.
	var spilled := false
	## Each column's numeric summary: {parts, low, high, sum, count}, or null
	## while it has read nothing numeric.
	var _summaries: Array = []
	var _values := 0
	var _tick := 0
	var _next := 0.0
	## The moment of the last row taken.
	var _last_moment: Variant = null

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_physics_priority = LAST_PRIORITY

	func _physics_process(_delta: float) -> void:
		if done:
			return
		if float(_tick) >= _next:
			if not is_instance_valid(target) or not target.is_inside_tree():
				stop("node_gone")
				return
			var row := [Time.get_ticks_msec() - started_msec, _tick]
			var raw := []
			for entry in names:
				var value: Variant = target.get_indexed(NodePath(entry[0]))
				raw.append(value)
				row.append(Codec.property_to_json(value, entry[1], scene_root))
			for call in calls:
				var called: Variant = null
				var on: Variant = call["node"]
				if is_instance_valid(on) and (on as Node).is_inside_tree():
					called = (on as Node).callv(call["method"], call["args"])
				raw.append(called)
				row.append(Codec.to_json(called, scene_root))
			_summarize(raw)
			var size: Array = Codec.json_size(row)
			# A row sits three levels below the answer: the answer, its block,
			# the block's rows. Past that, the rows go to a file.
			if not spilled and (rows.size() >= most_rows or (most_values > 0 and _values + int(size[0]) > most_values) or (most_depth > 0 and 3 + int(size[1]) > most_depth)):
				spilled = true
			rows.append(row)
			_values += int(size[0])
			_next += every
			if clock != null:
				_last_moment = clock.stamp()
				if rows.size() == 1:
					block["from"] = _last_moment
		_tick += 1
		if _tick >= total_ticks:
			stop("")

	## Adds one reading's raw values to each column's summary.
	func _summarize(raw: Array) -> void:
		if _summaries.size() < raw.size():
			_summaries.resize(raw.size())
		for index in raw.size():
			var parts := _parts_of(raw[index])
			if parts.is_empty():
				continue
			var column: Variant = _summaries[index]
			if column == null:
				var names_of := PackedStringArray()
				for part in parts:
					names_of.append(part[0])
				var empty := PackedFloat64Array()
				empty.resize(parts.size())
				column = {"parts": names_of, "low": empty.duplicate(), "high": empty.duplicate(), "sum": empty.duplicate(), "count": 0}
				_summaries[index] = column
			if (column["parts"] as PackedStringArray).size() != parts.size():
				continue
			var low: PackedFloat64Array = column["low"]
			var high: PackedFloat64Array = column["high"]
			var sum: PackedFloat64Array = column["sum"]
			var first := int(column["count"]) == 0
			for i in parts.size():
				var number: float = parts[i][1]
				low[i] = number if first else minf(low[i], number)
				high[i] = number if first else maxf(high[i], number)
				sum[i] += number
			column["low"] = low
			column["high"] = high
			column["sum"] = sum
			column["count"] = int(column["count"]) + 1

	## Each numeric column's minimum, maximum and mean, a vector by its
	## components and a transform by its origin's: [{column, min, max, mean}].
	func summary() -> Array:
		var columns: Array = Array(block.get("properties", PackedStringArray()))
		columns.append_array(block.get("calls", []))
		var out := []
		for index in mini(_summaries.size(), columns.size()):
			var column: Variant = _summaries[index]
			if column == null or int(column["count"]) == 0:
				continue
			var parts: PackedStringArray = column["parts"]
			for i in parts.size():
				out.append({
					"column": str(columns[index]) + ("" if parts[i].is_empty() else "." + parts[i]),
					"min": snappedf(column["low"][i], 0.0001),
					"max": snappedf(column["high"][i], 0.0001),
					"mean": snappedf(column["sum"][i] / int(column["count"]), 0.0001),
				})
		return out

	## A value's numbers by name: a number as itself, a vector by its
	## components, a transform by its origin's; nothing for anything else.
	static func _parts_of(value: Variant) -> Array:
		match typeof(value):
			TYPE_INT, TYPE_FLOAT:
				return [["", float(value)]]
			TYPE_VECTOR2, TYPE_VECTOR2I:
				return [["x", float(value.x)], ["y", float(value.y)]]
			TYPE_VECTOR3, TYPE_VECTOR3I:
				return [["x", float(value.x)], ["y", float(value.y)], ["z", float(value.z)]]
			TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_QUATERNION:
				return [["x", float(value.x)], ["y", float(value.y)], ["z", float(value.z)], ["w", float(value.w)]]
			TYPE_TRANSFORM3D:
				var origin: Vector3 = (value as Transform3D).origin
				return [["origin.x", origin.x], ["origin.y", origin.y], ["origin.z", origin.z]]
			TYPE_TRANSFORM2D:
				var origin_2d: Vector2 = (value as Transform2D).origin
				return [["origin.x", origin_2d.x], ["origin.y", origin_2d.y]]
		return []

	## Ends the reading; a `why` is kept in the block with when it happened.
	func stop(why: String) -> void:
		if done:
			return
		done = true
		set_physics_process(false)
		if why != "":
			block["ended"] = why
			block["ended_at_ms"] = Time.get_ticks_msec() - started_msec
		if _last_moment != null:
			block["to"] = _last_moment
		finished.emit()
