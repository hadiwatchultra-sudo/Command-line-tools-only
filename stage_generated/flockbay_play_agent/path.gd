extends RefCounted

## Cursor paths that travel the way a hand moves a mouse, for the input
## handler: the motion events between where the cursor is and where it goes,
## and what Godot's own hover saw on the way.
##
## A path is a straight line from where the cursor is to its target, so it goes
## through whatever lies between, never around it: a row of tickets or a menu
## in the way is crossed as a player's hand crosses it. How long it takes
## follows Fitts's law, MT = FITTS_A_MS + FITTS_B_MS * log2(D / W + 1), where D
## is the distance and W the target's width along the line of approach (the
## chord of its rect through its centre, or POINT_WIDTH for a point, or a node
## that is not a Control): 600 px to a 40 px wide target takes 1 s, 100 px to
## it 0.56 s. Along the line the cursor follows a minimum-jerk profile,
## s(t) = 10t^3 - 15t^4 + 6t^5, so it starts and stops still and is fastest
## halfway, as a reaching hand is. Past OVERSHOOT_FROM_PX it overshoots the
## target along the same line by OVERSHOOT_SHARE of the distance (at most
## OVERSHOOT_MOST_PX) in PRIMARY_SHARE of the time, and comes back in the rest.
## Nothing in it is random: the same start, target and options give the same
## positions at the same elapsed time, so a tick-timed timeline plays a path
## the same way every run.
##
## Hover is Godot's own, never worked out from geometry: the
## `Viewport.gui_get_hovered_control()` of the root, of each visible embedded
## Window and of each SubViewport a hovered SubViewportContainer shows, each
## with the ancestors that get `mouse_entered` with it (mouse filter not
## Ignore, up to and with the first Stop, stopping at a top-level item, as
## viewport.cpp walks them). That set is what fires `mouse_entered` and
## `mouse_exited`, so it is what a game reacts to.

const Codec := preload("codec.gd")
const FITTS_A_MS := 200.0
const FITTS_B_MS := 200.0
## The width a target with no rect of its own is given: a point, a 2D or a 3D
## node.
const POINT_WIDTH := 20.0
const OVERSHOOT_FROM_PX := 500.0
const OVERSHOOT_SHARE := 0.04
const OVERSHOOT_MOST_PX := 60.0
## The share of the time the reach to the overshoot takes; the way back takes
## the rest.
const PRIMARY_SHARE := 0.8
## How long the cursor rests on its target before a press, and before a drag
## carries what it picked up.
const DWELL_DEFAULT_MS := 120
const DWELL_MOST_MS := 5000
## The least and most a path may be asked to take.
const PATH_LEAST_MS := 16
const PATH_MOST_MS := 10000
## The longest Fitts's law gives on any screen: 4000 px to a 1 px target.
const FITTS_MOST_MS := 2600
## The most nodes inside a Control read for the text it shows.
const SHOWN_TEXT_LOOKS := 24


## A step's `path` read into `{ms?, dwell_ms}`, or the words for what is
## wrong with it. `true` is every default.
static func options(value: Variant, step: int) -> Variant:
	var shape := "Step %d's path is true, or {\"ms\": 900, \"dwell_ms\": 150}: how long the travel takes (Fitts's law when left out) and how long the cursor rests on its target before it presses (%d ms when left out)." % [step, DWELL_DEFAULT_MS]
	if value is bool:
		return {"dwell_ms": DWELL_DEFAULT_MS} if value else shape
	if not (value is Dictionary):
		return shape
	var asked := value as Dictionary
	for key in asked:
		if not key in ["ms", "dwell_ms"]:
			return shape
		if not (asked[key] is int or asked[key] is float):
			return shape
	var out := {"dwell_ms": clampi(int(asked.get("dwell_ms", DWELL_DEFAULT_MS)), 0, DWELL_MOST_MS)}
	if asked.has("ms"):
		out["ms"] = clampi(int(asked["ms"]), PATH_LEAST_MS, PATH_MOST_MS)
	return out


## The width of `rect` along `direction` through its centre: what a hand
## aiming along that line has to land in.
static func width_along(rect: Rect2, direction: Vector2) -> float:
	if direction.length_squared() < 0.0001 or not rect.has_area():
		return POINT_WIDTH
	var unit := direction.normalized()
	var half := INF
	if absf(unit.x) > 0.0001:
		half = minf(half, rect.size.x * 0.5 / absf(unit.x))
	if absf(unit.y) > 0.0001:
		half = minf(half, rect.size.y * 0.5 / absf(unit.y))
	return maxf(1.0, half * 2.0)


## How a path from `from` to `to` travels: `{from, to, aim, ms, primary_ms,
## distance, width, overshoot}`. `aim` is where the reach goes (past `to` when
## it overshoots), `ms` the whole travel and `primary_ms` the reach. `asked`
## is the step's path options; its `ms` replaces Fitts's law.
static func plan(from: Vector2, to: Vector2, width: float, asked: Dictionary) -> Dictionary:
	var distance := from.distance_to(to)
	var fitted := FITTS_A_MS + FITTS_B_MS * log(distance / maxf(width, 1.0) + 1.0) / log(2.0)
	var ms := float(asked.get("ms", minf(fitted, FITTS_MOST_MS))) if distance >= 0.5 else 0.0
	var overshoot := 0.0
	if distance > OVERSHOOT_FROM_PX:
		overshoot = minf(distance * OVERSHOOT_SHARE, OVERSHOOT_MOST_PX)
	var aim := to + (to - from).normalized() * overshoot if overshoot > 0.0 else to
	return {
		"from": from,
		"to": to,
		"aim": aim,
		"ms": ms,
		"primary_ms": ms * PRIMARY_SHARE if overshoot > 0.0 else ms,
		"distance": distance,
		"width": width,
		"overshoot": overshoot,
	}


## Where the cursor is `elapsed_ms` into the travel `plan` describes.
static func position_at(plan: Dictionary, elapsed_ms: float) -> Vector2:
	var ms: float = plan["ms"]
	if elapsed_ms >= ms or ms <= 0.0:
		return plan["to"]
	var primary: float = plan["primary_ms"]
	if elapsed_ms < primary:
		return (plan["from"] as Vector2).lerp(plan["aim"], minimum_jerk(elapsed_ms / primary))
	return (plan["aim"] as Vector2).lerp(plan["to"], minimum_jerk((elapsed_ms - primary) / maxf(ms - primary, 1.0)))


## The share of the way a minimum-jerk reach has covered at `t` of its time.
static func minimum_jerk(t: float) -> float:
	var s := clampf(t, 0.0, 1.0)
	return s * s * s * (10.0 + s * (-15.0 + s * 6.0))


## A plan as an answer reads it: whole pixels and milliseconds.
static func plan_facts(plan: Dictionary) -> Dictionary:
	var out := {
		"from": _point(plan["from"]),
		"to": _point(plan["to"]),
		"ms": roundi(plan["ms"]),
		"distance": roundi(plan["distance"]),
		"width": roundi(plan["width"]),
	}
	if float(plan["overshoot"]) > 0.0:
		out["overshoot"] = roundi(plan["overshoot"])
	return out


static func _point(at: Vector2) -> Array:
	return [roundi(at.x), roundi(at.y)]


## What Godot's hover saw while a path played: each Control the mouse came to
## be over or left, as `mouse_entered` and `mouse_exited` fire, with the
## moment of the game it happened.
class Hover:
	var _agent: Node
	var _reader: Object
	## Each Control the mouse is over now, in Godot's sense, by instance id.
	## A game may free one while it is hovered, so what a crossing says of a
	## Control is read while it lives: `_known` keeps it by id.
	var _over := {}
	var _known := {}
	## Each crossing, in order: {control, path, class, text?, entered?,
	## entered_ms?, exited?, exited_ms?}. `entered` is the moment of the game
	## (the time handler's stamp) and `entered_ms` the time since the path set
	## out on the timeline's clock; both are missing for one the mouse was over
	## as the path set out, and `exited` for one it is still over.
	var crossings := []
	## Whether Godot hovered any Control at all while the path played.
	var seen := false
	## When the path set out, on the timeline's clock.
	var _began := 0

	func _init(agent: Node, reader: Object, began: int) -> void:
		_agent = agent
		_reader = reader
		_began = began
		_over = over_now()
		for id in _over:
			_known[id] = _entry(_over[id])
		seen = not _over.is_empty()

	## Reads the hover now, `at` on the timeline's clock, and keeps what
	## changed since the last look: the Controls the mouse left and the ones it
	## came over, each [control, entered]. Exits come before entries, as Godot
	## sends them. A Control the mouse left may have been freed.
	func look(at: int) -> Array:
		var now := over_now()
		if not now.is_empty():
			seen = true
		var changes := []
		var time: Object = _agent.handler("time")
		var stamp: Variant = time.stamp() if time != null else null
		for id in _over:
			if not now.has(id):
				changes.append([_over[id], false])
				for crossing in crossings:
					if crossing["id"] == id and not crossing.has("exited"):
						crossing["exited"] = stamp
						crossing["exited_ms"] = at - _began
				if not _crossed(id):
					var started: Dictionary = (_known[id] as Dictionary).duplicate()
					started["exited"] = stamp
					started["exited_ms"] = at - _began
					crossings.append(started)
		for id in now:
			if not _over.has(id):
				changes.append([now[id], true])
				var entry := _entry(now[id])
				_known[id] = entry
				entry = entry.duplicate()
				entry["entered"] = stamp
				entry["entered_ms"] = at - _began
				crossings.append(entry)
		_over = now
		return changes

	## The Controls the mouse is over now, by instance id.
	func over_now() -> Dictionary:
		var out := {}
		var root := _agent.get_tree().root
		_read_viewport(root, out)
		for window in root.get_embedded_subwindows():
			if window.visible:
				_read_viewport(window, out)
		return out

	## The deepest Control the mouse is over now, in the root or a window over it.
	func hovered() -> Control:
		var root := _agent.get_tree().root
		var windows := root.get_embedded_subwindows()
		for index in range(windows.size() - 1, -1, -1):
			var window: Window = windows[index]
			if window.visible and Codec.hovered_control(window) != null:
				return Codec.hovered_control(window)
		return Codec.hovered_control(root)

	## The crossings as an answer gives them, without the Controls themselves.
	func facts() -> Array:
		var out := []
		for crossing in crossings:
			var entry: Dictionary = crossing.duplicate()
			entry.erase("id")
			entry.erase("control")
			out.append(entry)
		return out

	## The text a Control shows: its own, else the first a Control inside it shows,
	## nearest first, as a panel that holds a label reads.
	static func shown_text(control: Control, reader: Object) -> String:
		var own: String = reader.ui_text(control)
		if not own.is_empty():
			return own
		var pending: Array = control.get_children()
		var looked := 0
		while not pending.is_empty() and looked < SHOWN_TEXT_LOOKS:
			var node: Node = pending.pop_front()
			looked += 1
			if node is Control and (node as Control).visible:
				var text: String = reader.ui_text(node)
				if not text.is_empty():
					return text
				pending.append_array(node.get_children())
		return ""


	func _crossed(id: int) -> bool:
		for crossing in crossings:
			if crossing["id"] == id:
				return true
		return false

	func _entry(control: Control) -> Dictionary:
		var entry := {"id": control.get_instance_id(), "control": control, "path": str(control.get_path()), "class": Codec.type_name(control)}
		var text := Hover.shown_text(control, _reader)
		if not text.is_empty():
			entry["text"] = text.left(80)
		return entry


	## The Control `viewport` holds the mouse over and every ancestor Godot
	## sends `mouse_entered` with it, and the same inside a SubViewport a
	## hovered SubViewportContainer shows.
	func _read_viewport(viewport: Viewport, out: Dictionary) -> void:
		var over := Codec.hovered_control(viewport)
		if over == null:
			return
		var item: CanvasItem = over
		while item != null:
			if item is Control:
				var control := item as Control
				var filter := Codec.mouse_filter(control)
				if filter != Control.MOUSE_FILTER_IGNORE:
					out[control.get_instance_id()] = control
				if filter == Control.MOUSE_FILTER_STOP:
					break
			if item.is_set_as_top_level():
				break
			item = item.get_parent() as CanvasItem
		if over is SubViewportContainer:
			for child in over.get_children():
				if child is SubViewport:
					_read_viewport(child, out)
