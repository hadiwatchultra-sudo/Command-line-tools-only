extends RefCounted

## Game time in the running game, as an agent sets it: the pause, the time
## scale, and stepping a paused game by physics ticks, so a moment that lasts
## one tick (a hit, a cut, a spawn, the frame a flag flips) is held on screen
## and can be read and pictured.
##
## Where a change lands. Every pause and resume the agent makes lands on one
## boundary in the frame: after the last node's _process and before the frame
## is drawn. So the frame drawn next shows the state the change was made on,
## and a physics tick is never cut in half: Godot runs the scene's
## _physics_process for a tick and then the physics servers' step, and
## SceneTree.paused switches the servers off (PhysicsServer3D.set_active), so
## a pause set between the two would skip the step of a tick whose scripts
## ran. A node processed last in every frame (Gate) is that boundary.
##
## Ticks. A node that pauses with the game and is processed last in every
## physics tick (Ticks) counts the ticks the game has run since the run
## began: the game tick every answer names. Engine.get_physics_frames() counts
## paused ticks too, and is named beside it for code that reads it.
##
## Game time. The same node adds up the delta each of those ticks was given,
## which Engine.time_scale scales: seconds of game time since the run began,
## standing still while the game is paused and running slow when its time is
## slowed, as the game's own timers and delta-driven clocks do. `stamp` is that
## moment, the tick and the seconds together; every answer an agent gets from
## the running game carries one, so answers from separate calls can be put in
## order and a game that ran on between them is seen to have run on.
##
## A step runs exactly N ticks and the process step after the last, then
## holds the game paused there. While it runs, the frame loop takes at most
## one physics tick per frame (Engine.max_physics_steps_per_frame), so no
## frame runs a second tick past the one the step stops after.
##
## The agent's pause is one of several. A game may pause itself (its own
## pause menu on Esc, say), and the Play shell pauses a game that keeps
## grabbing the cursor until the creator clicks into it (a game whose Game
## screen is not showing runs on, muted). The agent's pause:
##   - holds whatever else changes: the Game screen hidden and shown again,
##     the shell undoing its own pause, the game's code unpausing the tree;
##   - ends when the agent resumes, and when the creator presses a key or a
##     button in the game: the creator's hands win, as they do over played
##     input;
##   - leaves the tree, as it ends, the way the others want it: paused when
##     the game had paused itself, unless the agent asked to resume that too,
##     and paused while the shell holds it for the creator's click, which the
##     agent's resume never undoes (`paused_by` names it `cursor`).
##
## The time scale is Engine.time_scale: it scales the delta every _process
## and _physics_process is given, and the timers, tweens and animations that
## run on it, while the physics still ticks Engine.physics_ticks_per_second
## times a real second. It lasts until the run ends.

const TOPIC := "time"
const InputHandler := preload("input.gd")
## The Play shell, staged beside this agent.
const SHELL_FILE := "flockbay_play_shell.gd"
const LOWEST_SCALE := 0.01
const HIGHEST_SCALE := 10.0
const MOST_TICKS := 600
## How long a step may take before it gives up: this much, and this much per
## tick, enough for a game drawing ten frames a second.
const STEP_BASE_MSEC := 5000
const STEP_MSEC_PER_TICK := 100
## Above every priority a game gives its own nodes.
const LAST_PRIORITY := 2147483647

## How the tree is left when the agent's own reasons to pause it end.
enum Release { NONE, QUIET, ASKED }

## Every boundary: the last node's _process is done, the frame is not drawn.
signal boundary
signal _step_ended(ended: Dictionary)

var _agent: Node
var _gate: Gate
var _ticks: Ticks
var _shell: Node = null
## The agent's pause: flockbay_game_time's, or where a step stopped.
var _hold := false
## Pictures being taken of the frame the game is held on.
var _frame_holds := 0
## The game had paused itself when the agent's pause began.
var _found_game_paused := false
var _release := Release.NONE
var _hands: Node = null
var _taken_over_by := ""
## How the agent's pause last ended other than by the agent, for its next
## answer; empty once it pauses again.
var _released := ""
## The step running, {target, deadline, outcome}; empty when none runs.
var _step := {}


func _init(agent: Node) -> void:
	_agent = agent
	_gate = Gate.new()
	_gate.reached = _at_boundary
	_ticks = Ticks.new()
	agent.add_child.call_deferred(_gate)
	agent.add_child.call_deferred(_ticks)
	agent.get_tree().physics_frame.connect(_on_physics_tick)


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"set":
			return await set_time(params)
		"step":
			return await step(params)
	return _agent.failure("unknown_method", "The running game's time answers set and step, not '%s'." % verb)


## Sets the time scale and the agent's pause, each when named, and answers
## the state once both have landed.
func set_time(params: Dictionary) -> Variant:
	var scale := -1.0
	if params.has("scale"):
		var given: Variant = params["scale"]
		if not (given is float or given is int):
			return _agent.failure("bad_request", "Pass scale as a number, such as 0.1 for a tenth of the game's speed. Nothing was changed.")
		scale = float(given)
		if scale < LOWEST_SCALE or scale > HIGHEST_SCALE:
			return _agent.failure("bad_value", "scale is %s; it runs from %s to %s. To stop time, pass paused: true instead. Nothing was changed." % [scale, LOWEST_SCALE, HIGHEST_SCALE])
	if params.has("paused") and not (params["paused"] is bool):
		return _agent.failure("bad_request", "Pass paused as true or false. Nothing was changed.")
	if params.has("paused") and not _step.is_empty():
		return _agent.failure("step_running", "A step is advancing the game right now; it leaves the game paused when it ends. Ask again after its answer. Nothing was changed.")
	if scale > 0.0:
		Engine.time_scale = scale
	if params.has("paused"):
		if params["paused"]:
			_take_hold()
		else:
			_end_hold("")
			_release = Release.ASKED
		await boundary
	return state()


## Runs the game for `ticks` physics ticks and the process step after the
## last, and holds it paused there. A running game is paused first. The answer
## names the moment it began from (`from`) and the one it stopped on (`at`).
func step(params: Dictionary) -> Variant:
	var given: Variant = params.get("ticks", 1)
	if not (given is float or given is int) or int(given) < 1 or int(given) > MOST_TICKS:
		return _agent.failure("bad_value", "ticks is how many physics ticks to run, from 1 to %d. Nothing was stepped." % MOST_TICKS)
	var ticks := int(given)
	if not _step.is_empty():
		return _agent.failure("step_running", "Another step is advancing the game right now. Ask again after its answer. Nothing was stepped.")
	var tree := _agent.get_tree()
	var was_running := not tree.paused
	if not _hold:
		_take_hold()
		await boundary
	var from := _ticks.count
	var began := stamp()
	_step = {
		"target": from + ticks,
		"deadline": Time.get_ticks_msec() + STEP_BASE_MSEC + ticks * STEP_MSEC_PER_TICK,
		"began": Time.get_ticks_msec(),
		"outcome": "",
	}
	var most_steps := Engine.max_physics_steps_per_frame
	Engine.max_physics_steps_per_frame = 1
	var ended: Dictionary = await _step_ended
	Engine.max_physics_steps_per_frame = most_steps
	var ran := _ticks.count - from
	if ended["outcome"] == "creator":
		return _agent.failure("creator_took_over", "The creator pressed %s in the game after %d of %d ticks, so the game is theirs and runs on. Send nothing more, and tell them what you were checking." % [_taken_over_by, ran, ticks])
	var answer := state()
	answer["asked"] = ticks
	answer["ran"] = ran
	answer["from_tick"] = from
	# The moment the step began and the one it stopped on, which its picture
	# shows: the game is held there.
	answer["from"] = began
	answer["at"] = stamp()
	if was_running:
		answer["paused_first"] = true
	if ended["outcome"] == "timeout":
		answer["stopped"] = "timeout"
		answer["seconds"] = snappedf((Time.get_ticks_msec() - int(ended["began"])) / 1000.0, 0.01)
	if bool(params.get("screenshot", false)):
		var pictures: Object = _agent.handler("see")
		if pictures == null:
			answer["picture_missing"] = "This game has no picture handler staged."
		else:
			answer["picture"] = await pictures.screenshot(clampi(int(params.get("max_size", 1280)), 64, 1920))
	return answer


## The time scale, whether the tree is paused and by whom, and the game tick.
## `paused_by` names each reason: agent (this agent's pause, or a picture
## held on its frame), cursor (the Play shell holds a game that keeps grabbing
## the mouse until the creator clicks into it, and an agent's input never
## counts as that click), game (the game paused itself).
func state() -> Dictionary:
	var tree := _agent.get_tree()
	var out := {
		"time_scale": snappedf(Engine.time_scale, 0.0001),
		"paused": tree.paused,
		"paused_by": paused_by(),
		"tick": _ticks.count,
		"physics_frames": Engine.get_physics_frames(),
		"ticks_per_second": Engine.physics_ticks_per_second,
	}
	if not _step.is_empty():
		out["stepping"] = true
	if not _released.is_empty():
		out["released"] = _released
	return out


func paused_by() -> Array:
	var tree := _agent.get_tree()
	if not tree.paused:
		return []
	var by := []
	if _hold or _frame_holds > 0:
		by.append("agent")
	if (_hold and _found_game_paused) or by.is_empty():
		by.append("cursor" if shell_holds_cursor() else "game")
	return by


## Whether the Play shell holds the tree paused over a game that keeps
## grabbing the cursor, until the creator clicks into the game.
func shell_holds_cursor() -> bool:
	var shell := _the_shell()
	return shell != null and shell.has_method("holds_the_cursor_pause") and bool(shell.holds_the_cursor_pause())


## The game ticks run since the run began.
func tick() -> int:
	return _ticks.count


## The game time those ticks add up to, in seconds.
func game_seconds() -> float:
	return _ticks.seconds


## The moment the game is at: `{seconds, tick}`, seconds of game time since
## the run began (to the millisecond) and the game tick, with `paused` when
## the game is paused and `scale` when its time runs at another speed, so a
## reader knows why game time stood still or ran slow between two answers.
## A picture's hold on its frame alone is not a pause: the game runs on as
## soon as that frame is drawn.
func stamp() -> Dictionary:
	var out := {"seconds": snappedf(_ticks.seconds, 0.001), "tick": _ticks.count}
	if _paused_beyond_a_picture():
		out["paused"] = true
	if not is_equal_approx(Engine.time_scale, 1.0):
		out["scale"] = snappedf(Engine.time_scale, 0.0001)
	return out


## Whether the tree is paused for any reason other than a picture holding the
## frame it is of.
func _paused_beyond_a_picture() -> bool:
	if not _agent.get_tree().paused:
		return false
	if _frame_holds == 0 or _hold or not _step.is_empty():
		return true
	return _found_game_paused


## Whether the agent's pause holds the tree, with no picture or step under
## way, so input can play with `lift` and `hold_again` around it. Lifted, the
## tree stays paused only when the game had paused itself.
func held_by_agent() -> bool:
	return _hold and _frame_holds == 0 and _step.is_empty()


## Ends the agent's pause at the next boundary, with no words, so input
## played into it runs the game; `hold_again` takes it back.
func lift() -> void:
	_hold = false
	_stop_hands()
	_release = Release.QUIET
	await boundary


func hold_again() -> void:
	_take_hold()
	await boundary


## Whether a picture holds the game on its frame right now.
func frame_held() -> bool:
	return _frame_holds > 0


## Holds the game on the frame it is on, from now: called at a boundary, the
## frame drawn next is this state, and no tick runs until `thaw_frame`.
func freeze_frame() -> void:
	if not _wants_pause():
		_note_what_paused_it()
	_frame_holds += 1
	_agent.get_tree().paused = true


## The held frame is pictured: the game goes on now as it would have. Called
## right after the frame is drawn, the next tick runs as if nothing held it.
func thaw_frame() -> void:
	_frame_holds = maxi(0, _frame_holds - 1)
	_apply_now()


## Turns the picture's hold into the agent's pause, so the game stays on the
## frame it was pictured on.
func hold_from_here() -> void:
	_take_hold()


func _wants_pause() -> bool:
	return _hold or _frame_holds > 0


func _take_hold() -> void:
	if not _wants_pause():
		_note_what_paused_it()
	_hold = true
	_released = ""
	_release = Release.NONE
	_start_hands()


## Ends the agent's pause; `why` is how the creator ended it, when they did.
func _end_hold(why: String) -> void:
	_hold = false
	_stop_hands()
	if not why.is_empty():
		_released = why
		_release = Release.QUIET


## What had the tree paused when the agent began to hold it: only the game
## itself is remembered, since the shell undoes its own pauses.
func _note_what_paused_it() -> void:
	var tree := _agent.get_tree()
	_found_game_paused = tree.paused


## The last thing in every frame's process step, paused or not.
func _at_boundary() -> void:
	var tree := _agent.get_tree()
	if not _step.is_empty():
		_advance_step(tree)
	else:
		_watch_the_creator()
		if _wants_pause():
			if not tree.paused:
				tree.paused = true
		elif _release != Release.NONE:
			var asked := _release == Release.ASKED
			_release = Release.NONE
			_leave(tree, asked)
	boundary.emit()


## The start of every physics tick, before any node's _physics_process and
## before the physics servers step: a pause undone since the last boundary
## (the shell's own, the game's code) is put back before the tick runs, and a
## creator who took the game back has this tick.
func _on_physics_tick() -> void:
	if not _step.is_empty():
		return
	var tree := _agent.get_tree()
	_watch_the_creator()
	if _wants_pause():
		if not tree.paused:
			tree.paused = true
	elif _release == Release.QUIET and not _released.is_empty():
		_release = Release.NONE
		_leave(tree, false)


## The creator's hands end the agent's pause: a press in the game.
func _watch_the_creator() -> void:
	if not _hold:
		return
	if not _taken_over_by.is_empty():
		_end_hold("the creator pressed %s in the game" % _taken_over_by)


func _advance_step(tree: SceneTree) -> void:
	if not _taken_over_by.is_empty():
		_end_hold("the creator pressed %s in the game" % _taken_over_by)
		_release = Release.NONE
		_finish_step("creator")
		_leave(tree, false)
		return
	if _frame_holds > 0:
		tree.paused = true
		return
	if _ticks.count >= int(_step["target"]):
		tree.paused = true
		_finish_step("done")
		return
	if Time.get_ticks_msec() >= int(_step["deadline"]):
		tree.paused = true
		_finish_step("timeout")
		return
	# Runs on, over the pause the shell puts on a hidden Game screen too: the
	# agent asked for these ticks.
	tree.paused = false


func _finish_step(outcome: String) -> void:
	var ended := _step
	ended["outcome"] = outcome
	_step = {}
	_step_ended.emit(ended)


## The tree as it is wanted now, outside a boundary: a step runs on unless a
## picture holds it, a pause holds, else the agent lets go.
func _apply_now() -> void:
	var tree := _agent.get_tree()
	if not _step.is_empty():
		if _frame_holds == 0:
			tree.paused = false
		return
	if _wants_pause():
		tree.paused = true
		return
	_leave(tree, false)


## The agent no longer holds the tree: it is left paused for whoever else
## wants it so, else resumed. `asked` resumes a game that paused itself too,
## never the shell's pause over a game that keeps grabbing the cursor: a game
## running while it asks for the cursor every frame puts the creator's own
## cursor on its centre every frame, and only their click into it ends that.
func _leave(tree: SceneTree, asked: bool) -> void:
	if not tree.paused:
		return
	if _found_game_paused and (not asked or shell_holds_cursor()):
		return
	_found_game_paused = false
	tree.paused = false


func _start_hands() -> void:
	_taken_over_by = ""
	if _hands != null:
		return
	var hands := InputHandler.CreatorHands.new()
	hands.process_mode = Node.PROCESS_MODE_ALWAYS
	hands.pressed.connect(func(what: String) -> void:
		if _taken_over_by.is_empty():
			_taken_over_by = what)
	_agent.add_child(hands)
	_hands = hands


func _stop_hands() -> void:
	if _hands != null:
		_hands.queue_free()
		_hands = null


## The Play shell staged beside this agent; null in a game without it.
func shell() -> Node:
	return _the_shell()


func _the_shell() -> Node:
	if _shell != null and is_instance_valid(_shell):
		return _shell
	var path: String = _agent.get_script().resource_path.get_base_dir().path_join(SHELL_FILE)
	for child in _agent.get_tree().root.get_children():
		var script: Script = child.get_script()
		if script != null and script.resource_path == path:
			_shell = child
			return child
	return null


## Processed last in every frame, paused or not: where the agent's changes to
## the pause land.
class Gate:
	extends Node

	var reached: Callable

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_priority = LAST_PRIORITY

	func _process(_delta: float) -> void:
		reached.call()


## Counts the physics ticks the game runs and the game time they add up to:
## it pauses with the game, and is processed last in each tick, after the
## game's own _physics_process. Godot hands every _physics_process the tick's
## length times Engine.time_scale, so `seconds` is game time, not real time.
class Ticks:
	extends Node

	var count := 0
	var seconds := 0.0

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_PAUSABLE
		process_physics_priority = LAST_PRIORITY

	func _physics_process(delta: float) -> void:
		count += 1
		seconds += delta
