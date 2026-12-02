extends RefCounted

## Checks of the game's controls, played into the running game with the input
## handler's own timeline, so a check presses an action exactly as
## `game.input.play` does.
##
##   forward {action?, group?, seconds?}
##       Finds the first Node3D or Node2D in `group` ("player" by default),
##       lets it settle, measures how far it drifts with nothing pressed, then
##       holds `action` ("move_forward" by default) for `seconds` of game time
##       (0.5 by default) and compares where it went, less that drift, with
##       the node's own forward as it stood before the press: -basis.z laid
##       flat in 3D, and up (-y) turned by its global rotation in 2D. The
##       answer's `verdict` is forward_ok, moved_backward, moved_sideways,
##       did_not_move or skipped, with `why` on a skip. In 3D it also judges
##       the move against the current Camera3D's forward laid flat, so an
##       answer tells a reversed model apart from reversed input.
##
## A check never changes the game: it presses and lets go of the action, and
## reads positions.

const TOPIC := "controls"
const FAILURE_KEY := "__flockbay_agent_failure__"
const DEFAULT_ACTION := "move_forward"
const DEFAULT_GROUP := "player"
const DEFAULT_SECONDS := 0.5
## How long a check waits for the group to have a node, for a scene that
## spawns its player a little after it loads.
const WAIT_FOR_NODE_SECONDS := 2.0
## Ticks the node gets to land and settle before anything is measured.
const SETTLE_TICKS := 15
## The move within 45 degrees of a direction counts as that direction.
const COS_45 := 0.70710678
## Less than this, in metres in 3D and pixels in 2D, is not a move.
const LEAST_MOVE_3D := 0.05
const LEAST_MOVE_2D := 2.0
## A 2D node turned less than this, in radians, is read as unrotated.
const UNROTATED := 0.01

var _agent: Node
var _ticks := 0


func _init(agent: Node) -> void:
	_agent = agent


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"forward":
			return await forward(params)
	return _agent.failure("unknown_method", "The running game has no controls check called %s. It has forward." % verb)


## The forward check, as the header says.
func forward(params: Dictionary) -> Variant:
	var action := str(params.get("action", DEFAULT_ACTION)).strip_edges()
	var group := str(params.get("group", DEFAULT_GROUP)).strip_edges()
	var seconds := clampf(float(params.get("seconds", DEFAULT_SECONDS)), 0.05, 10.0)
	var tree := _agent.get_tree()
	var rate := maxi(1, Engine.physics_ticks_per_second)
	var press_ticks := maxi(1, roundi(seconds * rate))
	var base := {"action": action, "group": group}
	if not InputMap.has_action(action):
		return _skip(base, "no_action", {"actions": _game_actions()})
	var node: Node = null
	var waited := 0
	var most_wait := roundi(WAIT_FOR_NODE_SECONDS * rate)
	while true:
		node = _first_spatial(tree.get_nodes_in_group(group))
		if node != null or waited >= most_wait:
			break
		await tree.physics_frame
		waited += 1
	if node == null:
		var members := tree.get_nodes_in_group(group)
		if members.is_empty():
			return _skip(base, "no_player_node", {"waited_seconds": float(waited) / rate})
		return _skip(base, "player_not_2d_or_3d", {"members": members.map(func(member: Node) -> String: return "%s (%s)" % [_path_of(member), member.get_class()])})
	base["node"] = _path_of(node)
	base["class"] = node.get_class()
	base["dimension"] = "3d" if node is Node3D else "2d"
	base["members"] = tree.get_nodes_in_group(group).size()
	await _ticks_pass(tree, SETTLE_TICKS)
	if not is_instance_valid(node) or not node.is_inside_tree():
		return _skip(base, "player_left_tree", {})
	# Drift with nothing pressed: gravity, a conveyor, the end of a landing.
	var idle_from: Variant = _position_of(node)
	await _ticks_pass(tree, press_ticks)
	if not is_instance_valid(node) or not node.is_inside_tree():
		return _skip(base, "player_left_tree", {})
	var drift: Variant = _position_of(node) - idle_from
	var facing := _facing(node)
	var from: Variant = _position_of(node)
	var input: Object = _agent.handler("input")
	if input == null:
		return _agent.failure("bad_request", "This game has no input handler staged, so the check cannot press %s. Run it again." % action)
	_ticks = 0
	tree.physics_frame.connect(_count)
	var played: Variant = await input.play({"steps": [{"action": action, "hold_ticks": press_ticks}], "wait_after_ticks": 1})
	tree.physics_frame.disconnect(_count)
	if played is Dictionary and (played as Dictionary).has(FAILURE_KEY):
		return played
	if not is_instance_valid(node) or not node.is_inside_tree():
		return _skip(base, "player_left_tree", {})
	var ticks := maxi(1, _ticks)
	var moved: Variant = (_position_of(node) - from) - drift * (float(ticks) / press_ticks)
	var answer := base.duplicate()
	answer["ticks"] = ticks
	answer["seconds"] = float(ticks) / rate
	answer["paused"] = tree.paused
	if node is Node3D:
		var moved_3d: Vector3 = moved
		var flat := Vector2(moved_3d.x, moved_3d.z)
		var own := judge(flat, facing["forward"], facing["right"], LEAST_MOVE_3D)
		answer.merge(own)
		answer["moved"] = [moved_3d.x, moved_3d.y, moved_3d.z]
		answer["drift"] = [drift.x, drift.y, drift.z]
		answer["forward"] = [facing["forward"].x, 0.0, facing["forward"].y]
		var camera := (node as Node3D).get_viewport().get_camera_3d()
		if camera != null:
			var camera_facing := flat_facing_3d(camera.global_basis)
			if camera_facing["forward"] != Vector2.ZERO:
				var by_camera := judge(flat, camera_facing["forward"], camera_facing["right"], LEAST_MOVE_3D)
				by_camera["node"] = _path_of(camera)
				answer["camera"] = by_camera
	else:
		var moved_2d: Vector2 = moved
		var own_2d := judge(moved_2d, facing["forward"], facing["right"], LEAST_MOVE_2D)
		# Godot's own 2D facing is +X; a turned node that went that way is going forward.
		if own_2d["verdict"] == "moved_sideways" and absf((node as Node2D).global_rotation) > UNROTATED:
			var along_x := judge(moved_2d, Vector2.RIGHT.rotated((node as Node2D).global_rotation), Vector2.DOWN.rotated((node as Node2D).global_rotation), LEAST_MOVE_2D)
			if along_x["verdict"] == "forward_ok":
				own_2d = along_x
				own_2d["facing_axis"] = "+x"
		answer.merge(own_2d)
		answer["moved"] = [moved_2d.x, moved_2d.y]
		answer["drift"] = [drift.x, drift.y]
		answer["forward"] = [facing["forward"].x, facing["forward"].y]
	if not answer.has("facing_axis"):
		answer["facing_axis"] = "-z" if node is Node3D else "-y"
	return answer


## Where a move went against a facing, in the plane: forward_ok within 45
## degrees of `forward`, moved_backward within 45 degrees of its opposite,
## moved_sideways between them (with `side`, by `right`), did_not_move under
## `least`. `angle_degrees` is the angle from forward, 0 to 180.
static func judge(moved: Vector2, forward: Vector2, right: Vector2, least: float) -> Dictionary:
	var distance := moved.length()
	if forward.length() < 0.0001:
		return {"verdict": "skipped", "why": "facing_vertical", "distance": distance}
	if distance < least:
		return {"verdict": "did_not_move", "distance": distance}
	var along := moved.normalized().dot(forward.normalized())
	var angle := rad_to_deg(acos(clampf(along, -1.0, 1.0)))
	if along >= COS_45:
		return {"verdict": "forward_ok", "distance": distance, "angle_degrees": angle}
	if along <= -COS_45:
		return {"verdict": "moved_backward", "distance": distance, "angle_degrees": angle}
	return {"verdict": "moved_sideways", "distance": distance, "angle_degrees": angle, "side": "right" if moved.dot(right) > 0.0 else "left"}


## A 3D basis's forward (-z) and right (+x) laid flat on the XZ plane, as
## (x, z); forward is zero when the basis looks straight up or down.
static func flat_facing_3d(basis: Basis) -> Dictionary:
	var ahead := -basis.z
	var side := basis.x
	var flat := Vector2(ahead.x, ahead.z)
	var flat_side := Vector2(side.x, side.z)
	return {
		"forward": flat.normalized() if flat.length() > 0.0001 else Vector2.ZERO,
		"right": flat_side.normalized() if flat_side.length() > 0.0001 else Vector2.ZERO,
	}


## A 2D node's forward, up (-y) turned by its rotation, and its right.
static func facing_2d(rotation: float) -> Dictionary:
	return {"forward": Vector2.UP.rotated(rotation), "right": Vector2.RIGHT.rotated(rotation)}


func _facing(node: Node) -> Dictionary:
	if node is Node3D:
		return flat_facing_3d((node as Node3D).global_basis)
	return facing_2d((node as Node2D).global_rotation)


func _position_of(node: Node) -> Variant:
	if node is Node3D:
		return (node as Node3D).global_position
	return (node as Node2D).global_position


func _first_spatial(nodes: Array) -> Node:
	for node in nodes:
		if node is Node3D or node is Node2D:
			return node
	return null


func _skip(base: Dictionary, why: String, more: Dictionary) -> Dictionary:
	var answer := base.duplicate()
	answer["verdict"] = "skipped"
	answer["why"] = why
	answer.merge(more)
	return answer


func _game_actions() -> Array:
	var names := []
	for existing in InputMap.get_actions():
		if not str(existing).begins_with("ui_"):
			names.append(str(existing))
	return names


func _path_of(node: Node) -> String:
	var scene := _agent.get_tree().current_scene
	if scene != null and (node == scene or scene.is_ancestor_of(node)):
		return str(scene.get_path_to(node)) if node != scene else str(scene.name)
	return str(node.get_path())


func _ticks_pass(tree: SceneTree, count: int) -> void:
	for i in count:
		await tree.physics_frame


func _count() -> void:
	_ticks += 1
