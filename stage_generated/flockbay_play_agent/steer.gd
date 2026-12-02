extends RefCounted

## A step that steers the player controller to a point with the game's own
## input actions, every physics tick, the way the channel's walker and
## vehicle drivers do: `walk_to` and `drive_to` in an input timeline.
##
##   walk_to  {node, to | path, actions: {forward, back, left, right},
##             relative_to: "camera" | "node", within, timeout_ms}
##       Presses the movement actions that point the node at the target: the
##       direction to it, in the current camera's frame (its forward and right
##       laid flat) or the node's own facing, split into forward/back and
##       left/right with each action's strength the share of that axis, and an
##       axis under SIDE_FLOOR of the way left out, so a game that reads keys
##       as on or off moves in one of eight directions and closes in. Released
##       once the node is `within` of the target.
##   drive_to {node, to | path, actions: {throttle, brake?, left, right},
##             forward, within, timeout_ms}
##       Steers by the signed angle between the node's forward and the target,
##       harder the larger it is, with throttle while the target is ahead and
##       less of it in a tight turn; brakes when the node comes on faster than
##       it can stop inside `within`.
##
## `to` is [x, y, z] in a 3D game, [x, y] in 2D, or a node's path (followed as
## it moves). `path` is a list of them, reached in order. The actions are the
## game's own names, read from its input map; an unknown one is refused with
## the names the game has. A step that runs out answers `not_reached` with the
## node's last position and the distance left. Every action it pressed is let
## go when it ends.

const Codec := preload("codec.gd")
const MARK := "flockbay_agent"
const WITHIN_DEFAULT := 0.5
const WAIT_DEFAULT_MS := 20000
const WAIT_MOST_MS := 120000
## A movement axis taking less of the way than this is not pressed: about
## sin(22.5 degrees), the edge between eight directions.
const SIDE_FLOOR := 0.38
## How much steering a radian of angle asks for, and the angle above which
## the throttle eases off.
const STEER_GAIN := 2.0
const TIGHT_TURN := 1.0

var kind := ""
var node: Node = null
var asked := ""
var tree: SceneTree
var reader: Object
var actions := {}
var relative_to := "camera"
var forward_axis := "-z"
var within := WITHIN_DEFAULT
var wait_ms := WAIT_DEFAULT_MS
## What `wait_ms` is measured on, in milliseconds: the wall clock unless the
## timeline names its own (game time, on a tick-timed timeline).
var clock: Callable = Callable(Time, "get_ticks_msec")
## Each target: a Vector3 / Vector2, or a node path followed as it moves.
var _targets := []
var _at := 0
var _held := {}
var _last_position: Variant = null
var _ticks := 0
var _started_ms := 0
var _last_distance := INF


func _init(tree_reader: Object, scene_tree: SceneTree) -> void:
	reader = tree_reader
	tree = scene_tree


## Takes the step from a request. Empty when it can steer, else "code: words".
func take(step_kind: String, spec: Variant, what: String) -> String:
	kind = step_kind
	var needed: Array = ["forward", "back", "left", "right"] if kind == "walk_to" else ["throttle", "left", "right"]
	var example := "{\"node\": \"Player\", \"to\": [10, 0, 4], \"actions\": {%s}}" % ", ".join(needed.map(func(name): return "\"%s\": \"<the game's action>\"" % name))
	if not (spec is Dictionary):
		return "bad_request: %s's %s is an object, such as %s." % [what, kind, example]
	var asked_spec: Dictionary = spec
	asked = str(asked_spec.get("node", "")).strip_edges()
	if asked.is_empty():
		return "bad_request: %s's %s needs the node it moves, the player controller, such as %s." % [what, kind, example]
	var found: Variant = reader.resolve_node(asked)
	if Codec.is_error(found):
		var body: Dictionary = Codec.error_body(found)
		return "%s: %s" % [body["code"], body["message"]]
	if not (found is Node3D or found is Node2D):
		return "bad_request: %s is a %s; %s moves a Node3D or a Node2D, such as a CharacterBody3D or a VehicleBody3D." % [asked, Codec.type_name(found), kind]
	node = found
	var given: Variant = asked_spec.get("actions")
	if not (given is Dictionary):
		return "bad_request: %s's %s needs actions, the game's own input action for each of %s, such as %s." % [what, kind, ", ".join(needed), example]
	var unknown := PackedStringArray()
	for role in (given as Dictionary):
		if role not in ["forward", "back", "left", "right", "throttle", "brake"]:
			return "bad_request: %s's %s takes actions for %s, not '%s'." % [what, kind, ", ".join(needed + (["brake"] if kind == "drive_to" else [])), role]
		var action := str(given[role])
		if not InputMap.has_action(action):
			unknown.append(action)
		actions[role] = action
	for role in needed:
		if not actions.has(role):
			return "bad_request: %s's %s needs an action for %s, one of the game's own." % [what, kind, role]
	if not unknown.is_empty():
		var names := PackedStringArray()
		for existing in InputMap.get_actions():
			if not str(existing).begins_with("ui_"):
				names.append(str(existing))
		return "bad_value: The game has no input action %s. Its actions: %s. Read them with flockbay_project_settings." % [", ".join(unknown), ", ".join(names) if not names.is_empty() else "none"]
	if asked_spec.has("path"):
		if not (asked_spec["path"] is Array) or (asked_spec["path"] as Array).is_empty():
			return "bad_request: %s's path is a list of points to reach in order." % what
		for point in asked_spec["path"]:
			var target: Variant = _target(point)
			if target is String:
				return "bad_value: %s's path: %s" % [what, target]
			_targets.append(target)
	elif asked_spec.has("to"):
		var target: Variant = _target(asked_spec["to"])
		if target is String:
			return "bad_value: %s's to: %s" % [what, target]
		_targets.append(target)
	else:
		return "bad_request: %s's %s needs to (a point or a node's path) or path (a list of them)." % [what, kind]
	relative_to = str(asked_spec.get("relative_to", "camera"))
	if relative_to not in ["camera", "node"]:
		return "bad_request: %s's relative_to is \"camera\" or \"node\", not '%s'." % [what, relative_to]
	forward_axis = str(asked_spec.get("forward", "-z" if node is Node3D else "+x"))
	if forward_axis not in ["-z", "+z", "+x", "-x", "-y", "+y"]:
		return "bad_request: %s's forward is the axis the node faces along: -z (Godot's own), +z, +x, -x, or in 2D +x, -y." % what
	var reach: Variant = asked_spec.get("within", WITHIN_DEFAULT)
	if not (reach is int or reach is float) or float(reach) <= 0.0:
		return "bad_request: %s's within is a distance above 0." % what
	within = float(reach)
	var timeout: Variant = asked_spec.get("timeout_ms", WAIT_DEFAULT_MS)
	if not (timeout is int or timeout is float):
		return "bad_request: %s's timeout_ms is a number of milliseconds." % what
	wait_ms = clampi(int(timeout), 100, WAIT_MOST_MS)
	return ""


## One physics tick, as it begins: "" while it steers, "arrived" once the
## node is within reach of the last target, "not_reached" when it ran out,
## "gone" when the node left the tree. Presses what it needs and flushes it,
## so this tick's physics reads it.
func tick() -> String:
	if _ticks == 0:
		_started_ms = int(clock.call())
	_ticks += 1
	if not is_instance_valid(node) or not node.is_inside_tree():
		release()
		return "gone"
	var position: Variant = _position(node)
	var target: Variant = _where(_targets[_at])
	if target == null:
		release()
		return "gone"
	var to: Variant = target - position
	var distance: float = _flat(to).length()
	_last_distance = distance
	while distance <= within and _at < _targets.size() - 1:
		_at += 1
		target = _where(_targets[_at])
		if target == null:
			release()
			return "gone"
		to = target - position
		distance = _flat(to).length()
		_last_distance = distance
	if distance <= within:
		release()
		return "arrived"
	if int(clock.call()) - _started_ms >= wait_ms:
		release()
		return "not_reached"
	var wanted := _walk(_flat(to)) if kind == "walk_to" else _drive(_flat(to), position)
	var sent := false
	for role in actions:
		sent = _press(actions[role], float(wanted.get(role, 0.0))) or sent
	if sent:
		Input.flush_buffered_events()
	_last_position = position
	return ""


## Whether the steer holds `action` down now.
func holds(action: StringName) -> bool:
	return _held.has(String(action))


## Lets go of every action it holds, at once.
func release() -> void:
	var sent := false
	for action in _held.keys():
		sent = _press(action, 0.0) or sent
	if sent:
		Input.flush_buffered_events()


## What the step came to: {step kind, node, position, target, distance,
## reached (targets reached of all), ticks, after_ms}.
func facts() -> Dictionary:
	var out := {
		"kind": kind,
		"node": str(node.get_path()) if is_instance_valid(node) else asked,
		"distance": snappedf(_last_distance, 0.001),
		"reached": _at + (1 if _last_distance <= within else 0),
		"of": _targets.size(),
		"ticks": _ticks,
		"after_ms": int(clock.call()) - _started_ms if _ticks > 0 else 0,
	}
	if is_instance_valid(node) and node.is_inside_tree():
		out["position"] = Codec.to_json(_position(node))
		var target: Variant = _where(_targets[_at])
		if target != null:
			out["target"] = Codec.to_json(target)
	return out


## What a step that did not arrive says.
func not_reached_words() -> String:
	var seen := facts()
	return "%s did not bring %s within %.2f of its target in %.1f s: it is at %s, %.2f away, after %d of %d points. Check the actions move it (flockbay_game_input with a key), raise timeout_ms, or pick a point it can reach." % [
		kind, seen["node"], within, wait_ms / 1000.0, JSON.stringify(seen.get("position")), _last_distance, seen["reached"], seen["of"]]


## A point or a node to steer to, or the words for what is wrong with it.
func _target(value: Variant) -> Variant:
	if value is String:
		var found: Variant = reader.resolve_node(value)
		if Codec.is_error(found):
			return str(Codec.error_body(found)["message"])
		if not (found is Node3D or found is Node2D):
			return "%s is not a Node3D or Node2D, so it has no position to steer to." % value
		return found
	if value is Array:
		var numbers := (value as Array).filter(func(item): return item is int or item is float)
		if numbers.size() != (value as Array).size():
			return "a point is a list of numbers, such as [10, 0, 4]."
		if node is Node3D and numbers.size() == 3:
			return Vector3(numbers[0], numbers[1], numbers[2])
		if node is Node2D and numbers.size() == 2:
			return Vector2(numbers[0], numbers[1])
		return "a point in a %s game is %s." % ["3D" if node is Node3D else "2D", "[x, y, z]" if node is Node3D else "[x, y]"]
	return "a point is [x, y, z] (in 2D [x, y]) or a node's path."


## Where a target is now, or null when its node is gone.
func _where(target: Variant) -> Variant:
	if target is Node:
		if not is_instance_valid(target) or not (target as Node).is_inside_tree():
			return null
		return _position(target)
	return target


static func _position(of: Node) -> Variant:
	return (of as Node3D).global_position if of is Node3D else (of as Node2D).global_position


## The ground-plane part of a 3D offset; a 2D offset as it is.
static func _flat(offset: Variant) -> Variant:
	return Vector3(offset.x, 0.0, offset.z) if offset is Vector3 else offset


## A walk: forward/back and left/right, each the share of the way along that
## axis of the camera's frame or the node's facing.
func _walk(to: Variant) -> Dictionary:
	var axes := _frame()
	var way: Variant = to.normalized()
	var ahead: float = way.dot(axes[0])
	var side: float = way.dot(axes[1])
	return {
		"forward": ahead if ahead >= SIDE_FLOOR else 0.0,
		"back": -ahead if -ahead >= SIDE_FLOOR else 0.0,
		"right": side if side >= SIDE_FLOOR else 0.0,
		"left": -side if -side >= SIDE_FLOOR else 0.0,
	}


## A drive: the signed angle to the target off the node's nose steers it,
## and the throttle eases in a tight turn and gives way to the brake when the
## node comes on faster than it can stop within reach.
func _drive(to: Variant, position: Variant) -> Dictionary:
	var axes := _facing()
	var angle := atan2(to.dot(axes[1]), to.dot(axes[0]))
	var turn := clampf(angle * STEER_GAIN, -1.0, 1.0)
	var distance: float = to.length()
	var speed := 0.0
	if _last_position != null:
		var step_length: float = _flat(position - _last_position).length()
		speed = step_length * float(Engine.physics_ticks_per_second)
	var throttle := 1.0 if absf(angle) < TIGHT_TURN else 0.5
	var brake := 0.0
	# Stopping from `speed` at about its own pace takes about speed / 2 metres.
	if distance < within + speed * 0.5 and speed > 1.0:
		throttle = 0.0
		brake = 1.0
	return {"throttle": throttle, "brake": brake, "right": maxf(turn, 0.0), "left": maxf(-turn, 0.0)}


## The walk's forward and right, flat: the current camera's, or the node's.
func _frame() -> Array:
	if relative_to == "camera":
		if node is Node3D:
			var camera := node.get_viewport().get_camera_3d()
			if camera != null:
				var forward: Vector3 = _flat(-camera.global_basis.z).normalized()
				var right: Vector3 = _flat(camera.global_basis.x).normalized()
				if forward.length() > 0.0 and right.length() > 0.0:
					return [forward, right]
		else:
			var camera_2d := node.get_viewport().get_camera_2d()
			var rotation := camera_2d.global_rotation if camera_2d != null else 0.0
			return [Vector2.UP.rotated(rotation), Vector2.RIGHT.rotated(rotation)]
	return _facing()


## The node's forward and right, flat, by the axis it faces along.
func _facing() -> Array:
	if node is Node3D:
		var basis := (node as Node3D).global_basis
		var forward: Vector3
		match forward_axis:
			"+z":
				forward = basis.z
			"+x":
				forward = basis.x
			"-x":
				forward = -basis.x
			_:
				forward = -basis.z
		forward = _flat(forward).normalized()
		return [forward, forward.cross(Vector3.UP).normalized()]
	var transform := (node as Node2D).global_transform
	var forward_2d: Vector2
	match forward_axis:
		"-y":
			forward_2d = -transform.y
		"+y":
			forward_2d = transform.y
		"-x":
			forward_2d = -transform.x
		_:
			forward_2d = transform.x
	forward_2d = forward_2d.normalized()
	return [forward_2d, forward_2d.rotated(PI / 2.0)]


## Presses `action` at `strength`, or lets it go at 0, when that is a change.
## Answers whether an event went in.
func _press(action: String, strength: float) -> bool:
	var was: float = float(_held.get(action, 0.0))
	if is_equal_approx(was, strength):
		return false
	var event := InputEventAction.new()
	event.action = action
	event.pressed = strength > 0.0
	event.strength = clampf(strength, 0.0, 1.0)
	event.set_meta(MARK, true)
	Input.parse_input_event(event)
	if strength > 0.0:
		_held[action] = strength
	else:
		_held.erase(action)
	return true
