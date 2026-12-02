extends RefCounted

## A condition on the running game, the one shape every wait takes:
## {node, property, op, value, timeout_ms}.
##
## `op` is one of:
##   ==, !=          the property is (or is not) the value, converted to the
##                   property's type as flockbay_game_set converts one and
##                   compared as Godot compares it, floats and vectors to
##                   within float error;
##   <, <=, >, >=    the property is a number and so compares with the value;
##                   one component of a vector is `position:y`;
##   changes         the property is no longer what it was when the wait
##                   began, or when the node first came into the tree;
##   exists          the node is in the tree (no property).
## `equals` is shorthand for op == with that value. `timeout_ms` is real time
## (`timeout_seconds` reads the same), WAIT_DEFAULT_MS when none is named.
##
## {node, signal} in place of property and op holds once the node emits that
## signal after the wait began, with the emission's arguments. Its
## connection is this object's own, and `release` takes it off: every caller
## releases a condition when it is done with it.
##
## The node is read again by its path when it leaves the tree, and waited for
## at the path given when it is not there yet.

const Codec := preload("codec.gd")
const OPS := ["==", "!=", "<", "<=", ">", ">=", "changes", "exists"]
const ORDERED_OPS := ["<", "<=", ">", ">="]
const WAIT_DEFAULT_MS := 10000
const WAIT_LEAST_MS := 100
const WAIT_MOST_MS := 120000
## Built-in types made of floats, compared with their own is_equal_approx.
const APPROXIMATE_TYPES := [
	TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR4, TYPE_COLOR, TYPE_QUATERNION, TYPE_PLANE,
	TYPE_RECT2, TYPE_AABB, TYPE_BASIS, TYPE_TRANSFORM2D, TYPE_TRANSFORM3D,
]

var reader: Object
var tree: SceneTree
## The time handler, whose stamp is the moment of a signal's emission.
var clock: Object = null
var asked := ""
var property := ""
var op := "=="
## The value as it was sent, JSON.
var given: Variant = null
var wait_ms := WAIT_DEFAULT_MS
var node: Node = null
## The node's path from the root, once there is a node.
var path := ""
var info := {}
var expected: Variant = null
## Why the path named no node when the wait began.
var missing_words := ""
var last: Variant = null
var seen := false
var _before: Variant = null
var _has_before := false
## A signal condition: the signal, and what its first emission brought.
var signal_name := ""
var _fired := false
var _fired_args := []
var _fired_at: Variant = null
var _listened: Node = null
var _listen := Callable()


func _init(tree_reader: Object, scene_tree: SceneTree, time_handler: Object = null) -> void:
	reader = tree_reader
	tree = scene_tree
	clock = time_handler


## Takes the condition from a request, and finds its node if it is there.
## Empty when it can be waited on, else the words for what is wrong, with
## the code first: "code: words".
func take(rule: Variant, what: String) -> String:
	var example := "{\"node\": \"Main\", \"property\": \"score\", \"op\": \">=\", \"value\": 10}"
	if not (rule is Dictionary):
		return "bad_request: %s is an object, such as %s." % [what, example]
	var asked_rule: Dictionary = rule
	asked = str(asked_rule.get("node", "")).strip_edges()
	property = str(asked_rule.get("property", "")).strip_edges()
	if asked_rule.has("signal"):
		if asked_rule.has("op") or asked_rule.has("property") or asked_rule.has("equals"):
			return "bad_request: %s waits on a signal or on a property, not both: {\"node\": \"Goal\", \"signal\": \"body_entered\"}." % what
		signal_name = str(asked_rule["signal"]).strip_edges()
		op = "emits"
		if signal_name.is_empty():
			return "bad_request: %s's signal is the signal's name, such as body_entered." % what
	elif asked_rule.has("op"):
		op = str(asked_rule["op"]).strip_edges()
		given = asked_rule.get("value")
	elif asked_rule.has("equals"):
		op = "=="
		given = asked_rule["equals"]
	else:
		return "bad_request: %s needs op (%s) or a signal, such as %s." % [what, ", ".join(OPS), example]
	if op not in OPS and op != "emits":
		return "bad_request: %s's op is one of %s, not '%s'." % [what, ", ".join(OPS), op]
	if asked.is_empty():
		return "bad_request: %s needs the node it reads, such as %s." % [what, example]
	if property.is_empty() and op != "exists" and op != "emits":
		return "bad_request: %s needs the property it reads; only op exists needs none." % what
	if op in ["==", "!="] and not asked_rule.has("value") and not asked_rule.has("equals"):
		return "bad_request: %s with op %s needs the value it compares with." % [what, op]
	if op in ORDERED_OPS and not (given is int or given is float):
		return "bad_request: %s with op %s compares numbers, so its value is a number, not %s." % [what, op, JSON.stringify(given)]
	var timeout: Variant = asked_rule.get("timeout_ms")
	if timeout == null and asked_rule.get("timeout_seconds") != null:
		var seconds: Variant = asked_rule["timeout_seconds"]
		timeout = float(seconds) * 1000.0 if (seconds is int or seconds is float) else seconds
	if timeout != null:
		if not (timeout is int or timeout is float):
			return "bad_request: %s's timeout_ms is a number of milliseconds." % what
		wait_ms = clampi(int(timeout), WAIT_LEAST_MS, WAIT_MOST_MS)
	var found: Variant = reader.resolve_node(asked)
	if Codec.is_error(found):
		var body: Dictionary = Codec.error_body(found)
		if str(body["code"]) != "not_found":
			return "%s: %s" % [body["code"], body["message"]]
		missing_words = str(body["message"])
		return ""
	var bound: Variant = _bind(found)
	if Codec.is_error(bound):
		var body: Dictionary = Codec.error_body(bound)
		return "%s: %s" % [body["code"], body["message"]]
	return ""


## Whether the condition holds now, or an error value when a node that
## appeared at the path cannot be read that way. The first check of a
## `changes` takes the value it then waits to see change.
func check() -> Variant:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		node = null
		var again: Node = reader.node_named(path if not path.is_empty() else asked)
		if again == null:
			return false
		var bound: Variant = _bind(again)
		if Codec.is_error(bound):
			return bound
	seen = true
	if op == "exists":
		return true
	if op == "emits":
		return _fired
	last = node.get_indexed(Codec.property_path(property))
	match op:
		"==":
			return matches(last, expected)
		"!=":
			return not matches(last, expected)
		"changes":
			if not _has_before:
				_has_before = true
				_before = last.duplicate(true) if (last is Array or last is Dictionary) else last
				return false
			return not matches(last, _before)
	if not (last is int or last is float):
		return false
	match op:
		"<":
			return float(last) < expected
		"<=":
			return float(last) <= expected
		">":
			return float(last) > expected
	return float(last) >= expected


## The value last read, as JSON; null for exists and a signal.
func value_json() -> Variant:
	if op == "exists" or op == "emits" or not seen:
		return null
	return Codec.property_to_json(last, info, tree.current_scene)


## Takes a signal condition's connection off. Safe to call again.
func release() -> void:
	if _listened != null and is_instance_valid(_listened) and _listened.is_connected(signal_name, _listen):
		_listened.disconnect(signal_name, _listen)
	_listened = null


## The condition in one line: "Main:score >= 10".
func words() -> String:
	var who := path if not path.is_empty() else asked
	if op == "exists":
		return "%s exists" % who
	if op == "emits":
		return "%s emits %s" % [who, signal_name]
	if op == "changes":
		return "%s:%s changes" % [who, property]
	return "%s:%s %s %s" % [who, property, op, JSON.stringify(given)]


## What a wait that ran out says: what it waited for, for how long, and the
## value it last read.
func not_met_words(waited_ms: int) -> String:
	var seconds := waited_ms / 1000.0
	if not seen:
		var why := (" " + missing_words) if not missing_words.is_empty() else ""
		return "No node at '%s' was in the game during the %.1f s waited for %s.%s" % [asked, seconds, words(), why]
	if op == "changes":
		return "%s:%s stayed %s during the %.1f s waited." % [path, property, JSON.stringify(value_json()), seconds]
	if op == "emits":
		return "%s did not emit %s during the %.1f s waited." % [path, signal_name, seconds]
	return "%s did not hold during the %.1f s waited; %s:%s is %s now." % [words(), seconds, path, property, JSON.stringify(value_json())]


## The facts of a condition that held, for an answer: {condition, path,
## property?, value?, after_ms, already}.
func held(after_ms: int, already: bool) -> Dictionary:
	var out := {"condition": words(), "path": path, "after_ms": after_ms, "already": already}
	if op == "emits":
		out["signal"] = signal_name
		out["args"] = _fired_args
		if _fired_at != null:
			out["emitted_at"] = _fired_at
	elif op != "exists":
		out["property"] = property
		out["value"] = value_json()
	return out


## Watches `found`: its property, and the value converted to that property's
## type, or its signal. True, or an error value when either is wrong.
func _bind(found: Node) -> Variant:
	if op == "exists":
		node = found
		path = str(found.get_path())
		return true
	if op == "emits":
		if not found.has_signal(signal_name):
			var names := PackedStringArray()
			for described in found.get_signal_list():
				names.append(str(described["name"]))
			return Codec.error("unknown_signal", "%s has no signal '%s'.%s" % [found.get_path(), signal_name, Codec.suggest(signal_name, names)])
		release()
		_listen = _emitted
		found.connect(signal_name, _listen)
		_listened = found
		node = found
		path = str(found.get_path())
		return true
	var resolved: Variant = Codec.resolve_property(found, property)
	if Codec.is_error(resolved):
		return resolved
	if op in ["==", "!="]:
		var value: Variant = Codec.from_json(given, resolved["info"], tree.current_scene)
		if Codec.is_error(value):
			return value
		expected = value
	elif op in ORDERED_OPS:
		var current: Variant = found.get_indexed(Codec.property_path(property))
		if not (current is int or current is float):
			return Codec.error("bad_type", "%s:%s is %s, and op %s compares numbers. Name a number, such as one component of a vector (position:y) or the size of a list." % [
				found.get_path(), property, type_string(typeof(current)), op])
		expected = float(given)
	node = found
	path = str(found.get_path())
	info = resolved["info"]
	return true


## The signal's first emission since the wait began: its arguments, encoded
## as flockbay_game_get encodes a value, and the moment of the game.
func _emitted(a0: Variant = Codec.UNSET, a1: Variant = Codec.UNSET, a2: Variant = Codec.UNSET, a3: Variant = Codec.UNSET, a4: Variant = Codec.UNSET, a5: Variant = Codec.UNSET, a6: Variant = Codec.UNSET, a7: Variant = Codec.UNSET, a8: Variant = Codec.UNSET, a9: Variant = Codec.UNSET) -> void:
	var args := Codec.given([a0, a1, a2, a3, a4, a5, a6, a7, a8, a9])
	if _fired:
		return
	_fired = true
	for argument in args:
		_fired_args.append(Codec.to_json(argument, tree.current_scene))
	if clock != null:
		_fired_at = clock.stamp()


## Equal as Godot compares them, with floats and vectors equal to within
## float error, and a String equal to the StringName that spells it.
static func matches(current: Variant, wanted: Variant) -> bool:
	if (current is int or current is float) and (wanted is int or wanted is float):
		return is_equal_approx(float(current), float(wanted))
	if (current is String or current is StringName) and (wanted is String or wanted is StringName):
		return str(current) == str(wanted)
	if typeof(current) == typeof(wanted) and typeof(current) in APPROXIMATE_TYPES:
		return current.is_equal_approx(wanted)
	return Codec.same(current, wanted)


## Signals after the game's own work: on every physics tick after the last
## node's _physics_process, and on every frame after the last node's
## _process, while the game runs or is paused. A wait checks its condition on
## each, so a value the game changes in _physics_process is caught on the
## tick it changes.
class Checker:
	extends Node

	signal checked

	## Above every priority a game gives its own nodes.
	const LAST_PRIORITY := 2147483647

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_priority = LAST_PRIORITY
		process_physics_priority = LAST_PRIORITY

	func _physics_process(_delta: float) -> void:
		checked.emit()

	func _process(_delta: float) -> void:
		checked.emit()
