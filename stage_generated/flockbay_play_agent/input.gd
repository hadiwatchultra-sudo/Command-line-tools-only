extends RefCounted

## Input played into the running game on a timeline: keys with modifiers,
## mouse buttons at a position, mouse moves, the project's input actions,
## typed text and waits. Each step starts when the one before it ended, or
## at its own `at_ms`, so steps can overlap; a press is released after
## `hold_ms`. Events go in through `Input.parse_input_event`, as the engine's
## own do, and the real mouse and keyboard are never touched.
##
## The creator's hands win. Every event played here carries a mark; a key,
## mouse button or joypad button the creator presses in the game while a
## timeline runs ends it, and whatever the timeline was holding is let go.
##
## A game paused by its own code (its pause menu open) plays the timeline as it
## is, paused: input reaches the nodes that process while the tree is paused
## (PROCESS_MODE_ALWAYS, WHEN_PAUSED), so a timeline can open the game's pause
## menu, click its buttons and resume the game, and it does not stop when the
## game pauses itself under it. A game the agent paused (the time handler)
## plays the timeline: the agent's pause lifts while it plays and comes back
## once the timeline and its wait are done, so the picture and the readings
## end on the frame the input left, held there. A game the Play shell holds
## paused until the creator clicks into it (it keeps grabbing the cursor) is
## refused, naming what to do: an agent's click never counts as the creator's,
## since going in puts the game's grab on the creator's own cursor.
##
## Positions for the mouse are in the game's own view, the same pixels as a
## picture taken at scale 1, and reach the window the way the engine maps
## real mouse input. A move carries its `relative` and `screen_relative`. On
## Windows each pointer event also names where it went in as the agent's
## cursor, which the exits library answers the engine's GetCursorPos with while
## it holds (exits.gd), so game code that polls the mouse's place
## (get_global_mouse_position) reads where the agent's hand is.
##
## A step `{"look": {"dx", "dy", "over_ms" | "over_ticks"}}` moves the mouse
## by dx, dy in the game's view pixels without moving its position, as mouse
## look does under Input.MOUSE_MODE_CAPTURED: one InputEventMouseMotion a frame
## (16 ms) or a tick, each carrying its share in `relative` and
## `screen_relative` and the speed in `velocity`, so a controller reading any
## of them turns by the whole amount. None over_ms or over_ticks is one event.
##
## A joypad axis key takes a `value` from -1 to 1 for part tilt, as a stick
## gives: {"key": "Joypad Axis 0", "value": 0.5}. Without one, its + or - is
## full tilt that way.
##
## A `sample` reads one node's properties on physics ticks while the timeline
## plays, through the tree handler, on the timeline's own clock: a row at ms
## 300 was read 300 ms after the timeline started, where `at_ms` 300 starts.
##
## A timeline is timed in real milliseconds (`at_ms`, `hold_ms`, `wait_ms`,
## `wait_after_ms`) or in physics ticks (`at_tick`, `hold_ticks`,
## `wait_ticks`, `wait_after_ticks`), never both. Milliseconds are measured
## against the wall clock, so a frame hitch moves every later press. Ticks
## count SceneTree.physics_frame from the first one the timeline sees (tick
## 0); a tick's events go in as that signal fires, before any node's
## _physics_process for the tick, and are flushed there, so that tick's
## physics already reads them. The same ticks with the same seed play the
## same run, whatever the frame rate does.
##
## A step `{"until": condition}` (condition.gd) waits there: the timeline's
## clock stands still until the condition holds, then every later event plays
## that much later, so a key still held stays held while it waits. It is
## checked as each frame begins (milliseconds) or each tick begins (ticks),
## on what the frame or tick before it left. One that runs out stops the
## timeline as `condition_not_met`, everything held let go, with the value it
## last read. The answer's `until` says what each held on and when. An until
## of {node, signal} holds on that signal's first emission. A tick-timed
## timeline's untils and steers wait on game time, the physics steps the
## timeline saw, so a run faster or slower than the wall clock (a headless
## run, a filmed one) waits as long in the game; a millisecond one's wait on
## the wall clock.
##
## `fast: true` on a step of a tick-timed timeline is a span nobody needs to
## watch. While a devlog capture films (FLOCKBAY_DEVLOG_FILMING is its frame
## rate) the span runs FAST_SCALE physics steps to a drawn frame, each the
## game's own step, so the game plays it as at speed one and the movie spends
## an eighth of its frames on it; the answer's `fast` gives each span's ticks
## and its seconds in the clip, for the cut to drop. A timed step's span is
## its own length (a `wait_ticks`, a hold); an until's or a steer's is its
## wait. Anywhere else the game runs at its own speed.
##
## `signals` ([{node, signal}], signals.gd) are watched from the timeline's
## start to the end of its wait: every emission comes back in `signals`, with
## its moment and arguments, and nothing stays connected after.
##
## A step `{"click": {"node"} | {"text"} | {"position"}}` clicks: it waits, as
## an until does, for its target to be on screen (`timeout_ms`, 5 s by
## default), moves the mouse there in the game's view and presses `button`
## (left by default), and lets go on the next tick or frame. A node is clicked
## where it is drawn: a Control at its centre, any other 2D node at its origin
## through every canvas transform above it, a 3D node at its origin (a mesh's
## or other visual's at its bounding box's centre) through its viewport's
## current Camera3D, and a node in a SubViewport through the
## SubViewportContainer that shows it. A node that is not drawn at all (a
## plain Node, a Timer) is refused at once, naming what to click instead.
## `text` matches the text a control shows, exactly, else as a part of it
## ignoring case, preferring buttons; more than one match answers `ambiguous`
## with the candidates. `position` is [x, y] in the game's view. The answer's
## `clicked` says what each click hit and where. A node in an embedded Window
## (a popup, a dialog) is clicked through the window's place on screen.
##
## `path` on a click, a move_to or a drag (path.gd) moves the cursor there the
## way a hand does: from where it is, in a straight line through whatever lies
## between, one motion event a frame (milliseconds) or a tick (ticks), timed by
## Fitts's law with a minimum-jerk profile, overshooting a long reach, then
## resting on the target `dwell_ms` before it presses. The timeline's clock
## stands still while a path travels, as for an until. A path click holds the
## button DEFAULT_HOLD_MS. The answer's `paths` gives each path's legs and
## every Control Godot's hover entered and left on the way, with the moment of
## the game each happened, which is what fires `mouse_entered` and
## `mouse_exited`; a path on which Godot hovered nothing says why. Without
## `path` a click jumps and presses as above. A game may free and rebuild the
## target before the press (a card built again on each `mouse_entered`): a
## path holds the node it found only while it lives, the press goes where the
## cursor is, and the answer's `clicked` names the node the step's target
## finds then, or `gone` when none, with `under`, the Control the engine routes
## the press to, when it is another. A move_to may name its target as
## a click does, `{node}`, `{text}` or `{position}`, and then waits for it to
## show; [x, y] is one motion event at its place in the timeline, as before.
##
## A step `{"drag": {"from", "to"}}` (each a node, a text or a position, as a
## click takes them) travels to `from`, rests, presses `button` (left by
## default), rests, carries it to `to` with the button held, rests and lets
## go: a drag always travels as a hand does, and `path` tunes it. The answer's
## path for it says whether Godot started a GUI drag (`gui_is_dragging`) and
## whether the drop was taken (`gui_is_drag_successful`).
##
## `verify` on a press (a click, a drag, a key or an action), or on the whole
## timeline for every press, wraps it in a before-and-after record (verify.gd):
## the screen read as the cursor rests and just before the press, then on every
## look after it until it settles, at most 2.5 s, with the timeline's clock
## standing still meanwhile. A verified click with no path rests
## BASELINE_MS on its target before it presses. With a verified press anywhere
## in it, the timeline also watches the hover and the nodes shown on every
## look, so a path that sets out knows the panel the last hover opened, and
## learns for the rest of the run what changes on its own (a clock, traffic
## the game spawns). A mouse press's record names the Control the engine
## routes a press at the cursor to, or says that none takes it. The answer's
## `verify` gives each record and its flags. Without verify none of it runs.
##
## While a timeline plays, the exits handler (exits.gd) captures every address
## the game hands out of itself, and the answer's `exits` lists each one
## captured, verified or not, so a test never opens a real page.
##
## Every mouse event a timeline sends carries the mouse buttons the timeline
## holds in its `button_mask`, as the OS sends them, so a move while a key step
## holds Mouse Left drags. A move's `relative` is from where the cursor is as
## it goes in, and a press or a look with no position is where the cursor is
## then, so a path before it is followed.
##
## A step `{"set": {"node", "properties"}}` changes a node as
## `game.tree.set` does, at its place in the timeline: on a tick-timed
## timeline it lands with the input of its tick, before that tick's
## `_physics_process` (`_open_tick`), so a body is put somewhere and a key
## goes down on the same tick with no tick of the game in between. It takes
## no time. Every value is converted before any is set; one the node cannot
## take stops the timeline there with nothing of that step changed. The
## answer's `sets` says what each one set and the moment it did.
##
## `stats` (true, or {"series": true}) times every frame over the same span
## through the stats handler, so a hitch lines up with the input that caused
## it; the answer's `stats` is what a stats read of that span answers.
##
## `audio` (true) records the Master bus over the same span through the audio
## handler, from the frame the timeline starts on, so a sound lines up with
## the input that made it; the answer's `audio` is what a recording of that
## span answers. A timeline that ends in a failure keeps no recording.
##
## What a timeline holds down stays down until its own release. The Play shell
## lets go of a person's keys when the game's window loses the keyboard, and
## asks `holds_action` so that it leaves an action a timeline or its steer
## holds. An input the timeline holds that Godot stops reading as pressed all
## the same (the game released it, or its own window was deactivated) is not
## pressed again, since a second press is one the timeline did not ask for:
## the answer's `dropped` says which input and when.
##
## A run Play started with input plays it from the game's first frame
## (`play_opening`, started by the agent as that frame is processed), so no
## round trip stands between the run coming up and its first keys; `opening`
## answers with what `play` answered once that timeline is done. It is the
## same `play`: the same marks, the same creator's hands, the same pause.

const TOPIC := "input"
const Codec := preload("codec.gd")
const Condition := preload("condition.gd")
const Signals := preload("signals.gd")
const Steer := preload("steer.gd")
const Path := preload("path.gd")
const Verify := preload("verify.gd")
const Exits := preload("exits.gd")
const MARK := "flockbay_agent"
## A mouse event's place in the game's view, taken as it goes in: a move's
## target, whose `relative` is from where the cursor is then.
const TO_META := "flockbay_to"
## A mouse event that goes where the cursor is as it goes in.
const AT_CURSOR_META := "flockbay_at_cursor"
## The milliseconds since the move before, for a move's `velocity`.
const GAP_META := "flockbay_gap_ms"
const DEFAULT_HOLD_MS := 80
const CHARACTER_GAP_MS := 30
const DEFAULT_WAIT_AFTER_MS := 200
## The names each clock times a step by: `[at, hold, wait, wait after]`.
const MS_FIELDS := ["at_ms", "hold_ms", "wait_ms", "wait_after_ms"]
const TICK_FIELDS := ["at_tick", "hold_ticks", "wait_ticks", "wait_after_ticks"]
## What a look step is spread over, on each clock: `[ms, ticks]`.
const LOOK_OVER := ["over_ms", "over_ticks"]
## How far apart a millisecond timeline's look events are: a frame at 60.
const LOOK_EVENT_MS := 16
## How many physics steps a fast span runs to a drawn frame while it is filmed.
const FAST_SCALE := 8
## How long a click waits for its control when the step names no timeout.
const CLICK_WAIT_DEFAULT_MS := 5000
const CLICK_WAIT_MOST_MS := 120000
## The least time between two moves of a path on a millisecond clock: a frame
## of a 165 Hz display.
const PATH_MOVE_GAP_MS := 6
const FILMING_ENVIRONMENT := "FLOCKBAY_DEVLOG_FILMING"
const MOUSE_BUTTONS := {
	"left": MOUSE_BUTTON_LEFT, "right": MOUSE_BUTTON_RIGHT, "middle": MOUSE_BUTTON_MIDDLE,
	"wheel up": MOUSE_BUTTON_WHEEL_UP, "wheel down": MOUSE_BUTTON_WHEEL_DOWN,
	"wheel left": MOUSE_BUTTON_WHEEL_LEFT, "wheel right": MOUSE_BUTTON_WHEEL_RIGHT,
	"back": MOUSE_BUTTON_XBUTTON1, "forward": MOUSE_BUTTON_XBUTTON2,
}
## Where the input this run was started with stands.
enum Opening { NONE, PLAYING, DONE }

## The input this run was started with is done, and its answer kept.
signal opening_done

var _agent: Node
var _mouse := Vector2(-1, -1)
## The creator's press that ended the running timeline, once there is one.
var _taken_over_by := ""
var _watch: Node = null
## Each timeline in progress: `{held, steers}`, the presses whose release has
## not gone in yet and the steers of its steps.
var _running: Array[Dictionary] = []
var _opening := Opening.NONE
## What `play` answered for the input this run was started with, once done.
var _opening_answer: Variant = null
## The movie's frame rate while a devlog capture films this run; 0 otherwise.
var _filming_fps := 0
## What changes in this run on its own, as the timelines that verify a press
## saw it (verify.gd's Tracker): entry ids that are live and the paths of
## parents that are busy, for every later record.
var _learnt_live := {}
var _learnt_busy := {}


func _init(agent: Node) -> void:
	_agent = agent
	_filming_fps = maxi(0, OS.get_environment(FILMING_ENVIRONMENT).strip_edges().to_int())


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"play":
			return await play(params)
		"opening":
			return await opening()
	return _agent.failure("unknown_method", "The running game has no input called %s." % verb)


## Plays the input this run was started with. The agent calls it as the
## game's first frame is processed, so `at_ms` counts from that frame.
func play_opening(params: Dictionary) -> void:
	_opening = Opening.PLAYING
	end_opening(await play(params))


## Keeps the answer for the input this run was started with, for `opening`:
## what `play` answered, or why the input could not be played at all.
func end_opening(answer: Variant) -> void:
	_opening_answer = answer
	_opening = Opening.DONE
	opening_done.emit()


## What the input this run was started with came to: `play`'s answer, once its
## timeline, its wait and its readings are done. Asked again, the same answer.
func opening() -> Variant:
	if _opening == Opening.NONE:
		return _agent.failure("no_opening_input", "This run was started without input. Pass input to flockbay_play to play it from the first frame, or play it now with flockbay_game_input.")
	if _opening == Opening.PLAYING:
		await opening_done
	return _opening_answer


## Plays the timeline. Answers `{events, duration_ms, ticks?, from, at, picture?,
## samples?}` once the last event is in, its wait after has passed and the
## sample's window has closed, or says why it stopped. `from` and `at` are the
## moments of the game the timeline started and ended at; `ticks` is how many
## physics ticks a tick-timed timeline ran, its wait included.
func play(params: Dictionary) -> Variant:
	var steps: Variant = params.get("steps", [])
	if not (steps is Array) or (steps as Array).is_empty():
		return _agent.failure("bad_request", "Pass steps: a list of inputs, such as [{\"key\": \"Right\", \"hold_ms\": 1000}].")
	var tree := _agent.get_tree()
	var time: Object = _agent.handler("time")
	if tree.paused and time != null and time.shell_holds_cursor():
		return _agent.failure("game_paused", paused_words(_agent) + " Nothing was sent.")
	var lifts: bool = time != null and time.held_by_agent()
	var on_ticks: Variant = _timed_on_ticks(params, steps)
	if on_ticks is String:
		return _agent.failure("bad_request", "%s Nothing was played." % on_ticks)
	var clock := _clock(on_ticks)
	var verify_default: Variant = Verify.options(params.get("verify"), "verify")
	if verify_default is String:
		return _agent.failure("bad_request", "%s Nothing was played." % verify_default)
	# What a barrier's wait is measured on: game time on a tick-timed
	# timeline, counted as its ticks go by, the wall clock on the other.
	var game := {"ms": 0.0}
	var now := func() -> int: return int(game["ms"]) if on_ticks else Time.get_ticks_msec()
	var timeline := []
	var cursor := 0
	var event_count := 0
	# The until steps, each {until, step}, in order, and the most they may wait.
	var untils := []
	# The set steps, in order.
	var sets := []
	var untils_ms := 0
	# The before-and-after record of each press verified, in order.
	var records := []
	for i in (steps as Array).size():
		var step: Variant = steps[i]
		if not (step is Dictionary):
			_release(untils, null)
			return _agent.failure("bad_request", "Step %d must be an object. Nothing was played." % (i + 1))
		var placed: bool = step.has(clock["at"])
		var start: int = maxi(0, int(step[clock["at"]])) if placed else cursor
		var fast := bool(step.get("fast", false))
		if fast and not on_ticks:
			_release(untils, null)
			return _agent.failure("bad_request", "Step %d: fast runs a span of a tick-timed timeline faster while a devlog capture films it. Time this timeline in ticks (at_tick, hold_ticks, wait_ticks). Nothing was played." % (i + 1))
		# A press is recorded before and after when the step or the timeline
		# asks; the timeline's verify leaves the other steps alone.
		var a_press: bool = step.has("click") or step.has("drag") or step.has("key") or step.has("action")
		var checking: Variant = verify_default if a_press else null
		if step.has("verify"):
			if not a_press:
				_release(untils, null)
				return _agent.failure("bad_request", "Step %d: verify goes with a press: a click, a drag, a key or an action. Nothing was played." % (i + 1))
			checking = Verify.options(step["verify"], "Step %d's verify" % (i + 1))
			if checking is String:
				_release(untils, null)
				return _agent.failure("bad_request", "%s Nothing was played." % checking)
		var reader_of_record: Object = _agent.handler("tree")
		if checking != null and reader_of_record == null:
			_release(untils, null)
			return _agent.failure("bad_request", "This game has no tree handler staged, so a press cannot be verified. Press Play again. Nothing was played.")
		if step.has("until"):
			var reader_of_until: Object = _agent.handler("tree")
			if reader_of_until == null:
				_release(untils, null)
				return _agent.failure("bad_request", "This game has no tree handler staged, so a step cannot wait on a condition. Press Play again. Nothing was played.")
			var condition := Condition.new(reader_of_until, tree, time)
			var problem := condition.take(step["until"], "Step %d's until" % (i + 1))
			if not problem.is_empty():
				condition.release()
				_release(untils, null)
				var parts := problem.split(": ", true, 1)
				return _agent.failure(parts[0], "%s Nothing was played." % (parts[1] if parts.size() > 1 else problem))
			var waiting := {"until": condition, "step": i + 1, "fast": fast}
			untils.append(waiting)
			untils_ms += condition.wait_ms
			timeline.append([start, timeline.size(), waiting])
			cursor = maxi(cursor, start) if placed else start
			continue
		if step.has("walk_to") or step.has("drive_to"):
			var steer_kind := "walk_to" if step.has("walk_to") else "drive_to"
			var reader_of_steer: Object = _agent.handler("tree")
			if reader_of_steer == null:
				_release(untils, null)
				return _agent.failure("bad_request", "This game has no tree handler staged, so a step cannot find the node it moves. Press Play again. Nothing was played.")
			var steer := Steer.new(reader_of_steer, tree)
			steer.clock = now
			var steer_problem := steer.take(steer_kind, step[steer_kind], "Step %d" % (i + 1))
			if not steer_problem.is_empty():
				_release(untils, null)
				var steer_parts := steer_problem.split(": ", true, 1)
				return _agent.failure(steer_parts[0], "%s Nothing was played." % (steer_parts[1] if steer_parts.size() > 1 else steer_problem))
			var steering := {"steer": steer, "step": i + 1, "fast": fast}
			untils.append(steering)
			untils_ms += steer.wait_ms
			timeline.append([start, timeline.size(), steering])
			cursor = maxi(cursor, start) if placed else start
			continue
		if step.has("set"):
			var reader_of_set: Object = _agent.handler("tree")
			if reader_of_set == null:
				_release(untils, null)
				return _agent.failure("bad_request", "This game has no tree handler staged, so a step cannot set a node. Press Play again. Nothing was played.")
			var asked_set: Variant = step["set"]
			if not asked_set is Dictionary or not (asked_set as Dictionary).get("node") is String or not (asked_set as Dictionary).get("properties") is Dictionary or ((asked_set as Dictionary)["properties"] as Dictionary).is_empty():
				_release(untils, null)
				return _agent.failure("bad_request", "Step %d: set takes a node and its properties, such as {\"set\": {\"node\": \"Player\", \"properties\": {\"global_position\": [0, 2, 0]}}}. Nothing was played." % (i + 1))
			var setting := {"set": {"spec": asked_set, "reader": reader_of_set}, "step": i + 1, "fast": false}
			sets.append(setting)
			timeline.append([start, timeline.size(), setting])
			cursor = maxi(cursor, start) if placed else start
			continue
		var hand: Variant = null
		if step.has("path"):
			if not (step.has("click") or step.has("move_to") or step.has("drag")):
				_release(untils, null)
				return _agent.failure("bad_request", "Step %d: path goes with a move_to, a click or a drag. Nothing was played." % (i + 1))
			hand = Path.options(step["path"], i + 1)
			if hand is String:
				_release(untils, null)
				return _agent.failure("bad_request", "%s Nothing was played." % hand)
		if step.has("click") or step.has("drag") or (step.has("move_to") and (hand != null or step["move_to"] is Dictionary)):
			var reader_of_pointer: Object = _agent.handler("tree")
			if reader_of_pointer == null:
				_release(untils, null)
				return _agent.failure("bad_request", "This game has no tree handler staged, so a step cannot find the control it points at. Press Play again. Nothing was played.")
			var pointing: Variant = _pointer_for(step, i + 1, hand, reader_of_pointer)
			if pointing is String:
				_release(untils, null)
				return _agent.failure("bad_request", "%s Nothing was played." % pointing)
			pointing["on_ticks"] = on_ticks
			if checking != null:
				var record := Verify.Record.new(_agent, reader_of_record, i + 1, str(pointing["kind"]), checking)
				pointing["verify"] = record
				records.append(record)
				untils_ms += Verify.SETTLE_MOST_MS + Verify.BASELINE_MS
			var pointer_item := {"pointer": pointing, "step": i + 1, "fast": fast}
			untils.append(pointer_item)
			untils_ms += _pointer_budget_ms(pointing)
			timeline.append([start, timeline.size(), pointer_item])
			cursor = maxi(cursor, start) if placed else start
			continue
		var built: Variant = _events_for(step, start, clock)
		if built is String:
			_release(untils, null)
			return _agent.failure("bad_value", "Step %d: %s Nothing was played." % [i + 1, built])
		if fast:
			timeline.append([start, timeline.size(), {"pace": true, "step": i + 1}])
		var verified: Object = null
		if checking != null:
			var mouse: bool = step.has("key") and parse_input(str(step["key"])) is InputEventMouseButton
			verified = Verify.Record.new(_agent, reader_of_record, i + 1, "action" if step.has("action") else "mouse" if mouse else "key", checking)
			records.append(verified)
			untils_ms += Verify.SETTLE_MOST_MS + Verify.BASELINE_MS
		var before_placed := false
		for timed in built["events"]:
			var event: InputEvent = timed[1]
			event.set_meta(MARK, true)
			# The screen is read just before the press goes in, after a move
			# that takes the cursor to where a mouse button presses.
			if verified != null and not before_placed and not (event is InputEventMouseMotion):
				timeline.append([timed[0], timeline.size(), {"verify_before": verified, "step": i + 1, "fast": false}])
				before_placed = true
			timeline.append([timed[0], timeline.size(), event])
			event_count += 1
		if verified != null:
			timeline.append([int(built["end"]), timeline.size(), {"verify_after": verified, "step": i + 1, "fast": false}])
		if fast:
			timeline.append([int(built["end"]), timeline.size(), {"pace": false, "step": i + 1}])
		cursor = maxi(cursor, int(built["end"])) if placed else int(built["end"])
	timeline.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var wait_after := maxi(0, int(params.get(clock["wait_after"], clock["wait_after_default"])))

	var started := Time.get_ticks_msec()
	var began: Variant = time.stamp() if time != null else null
	var reader: Object = null
	var sampler: Object = null
	var sample_for_timeline := false
	var signals: Object = null
	if params.get("signals") != null:
		var watcher: Object = _agent.handler("tree")
		if watcher == null:
			_release(untils, null)
			return _agent.failure("bad_request", "This game has no tree handler staged, so it cannot watch signals while input plays. Press Play again. Nothing was played.")
		signals = Signals.new(_agent, watcher)
		var problem: String = signals.begin(params["signals"])
		if not problem.is_empty():
			_release(untils, signals)
			return _agent.failure("bad_request", "%s Nothing was played." % problem)
	var sample: Variant = params.get("sample")
	if sample != null:
		if not (sample is Dictionary):
			_release(untils, signals)
			return _agent.failure("bad_request", "Pass sample as an object: {\"node\": \"Player\", \"properties\": [\"velocity\"]}. Nothing was played.")
		reader = _agent.handler("tree")
		if reader == null:
			_release(untils, signals)
			return _agent.failure("bad_request", "This game has no tree handler staged, so it cannot read while input plays. Press Play again. Nothing was played.")
		var window: Dictionary = (sample as Dictionary).duplicate()
		sample_for_timeline = not window.has("seconds")
		if sample_for_timeline:
			window["seconds"] = (cursor + wait_after) / float(clock["per_second"]) + untils_ms / 1000.0
		var begun: Variant = reader.sample_begin(window, started)
		if Codec.is_error(begun):
			_release(untils, signals)
			var body: Dictionary = Codec.error_body(begun)
			return _agent.failure(str(body["code"]), "%s Nothing was played." % body["message"])
		sampler = begun

	# Frame times across the timeline's span, so a hitch lines up with the
	# input that caused it.
	var stats: Object = null
	var stats_span: Object = null
	var stats_asked: Variant = params.get("stats")
	if stats_asked is Dictionary or (stats_asked is bool and stats_asked):
		stats = _agent.handler("stats")
		if stats == null:
			_release(untils, signals)
			return _agent.failure("bad_request", "This game has no stats handler staged, so it cannot time frames while input plays. Press Play again. Nothing was played.")
		stats_span = stats.span_begin(stats_asked is Dictionary and bool((stats_asked as Dictionary).get("series", false)))

	# The Master bus across the timeline's span, so a sound lines up with the
	# input that made it.
	var audio: Object = null
	var audio_span: Variant = null
	if bool(params.get("audio", false)):
		audio = _agent.handler("audio")
		if audio == null:
			if stats_span != null:
				stats.span_end(stats_span)
			_release(untils, signals)
			return _agent.failure("bad_request", "This game has no audio handler staged, so it cannot record while input plays. Press Play again. Nothing was played.")
		audio_span = audio.span_begin()
		# A failure that says why nothing is recorded, in place of the span.
		if audio_span is Dictionary:
			if stats_span != null:
				stats.span_end(stats_span)
			_release(untils, signals)
			return audio_span

	# The agent's pause lifts at this frame's boundary, before the next tick.
	if lifts:
		await time.lift()
	_start_watching()
	# A timeline with a verified press watches the hover and the nodes shown
	# between its presses, so a path that sets out knows the panel the last
	# hover opened.
	var tracker: Object = null
	if not records.is_empty():
		tracker = Verify.Tracker.new(_agent, _agent.handler("tree"), int(now.call()), records, _cursor, _learnt_live, _learnt_busy)
		for record in records:
			record.tracker = tracker
		for item in untils:
			if (item as Dictionary).has("pointer"):
				item["pointer"]["tracker"] = tracker
	# The game's exits are captured while the timeline plays (exits.gd).
	var exits: Object = _agent.handler("exits")
	if exits != null and not exits.has_method("agent_input"):
		exits = null
	if exits != null:
		exits.agent_input(true)
	var held := {}
	var steers := []
	for timed in timeline:
		if timed[2] is Dictionary and (timed[2] as Dictionary).has("steer"):
			steers.append(timed[2]["steer"])
	var running := {"held": held, "steers": steers}
	_running.append(running)
	# The inputs held that Godot stopped reading as pressed, once each.
	var let_go := {"seen": {}, "dropped": []}
	var played := 0
	var stopped := ""
	var ticks := 0
	# The barrier waiting (an until or a steer), the time it began, how it
	# ended when it ended the timeline, and each that held or arrived.
	var waiting: Variant = null
	var waiting_since := 0
	var waiting_end := ""
	var waited_for := []
	var steered := []
	var until_failed: Variant = null
	# The fast spans open, and each one run.
	var pace := {"depth": 0, "spans": [], "base": {}}
	if on_ticks:
		# The game's own physics ticks: one a held picture's pause stops is
		# not one, since a paused tree's physics does not step. A tick of a
		# tree the game paused itself is one: what processes while paused (a
		# pause menu) has it, and a timeline that resumes the game goes on.
		# The timeline's own tick stands still while a barrier waits or
		# steers; each is looked at as a tick begins, on what the tick before
		# it left.
		var next := 0
		var at := 0
		var end_tick := cursor + wait_after
		# Says when every node has had its _physics_process for the tick.
		var tick_end := TickEnd.new()
		_agent.add_child(tick_end)
		# What tick 0 opens with goes in before the first tick begins.
		var opened := _open_tick(timeline, next, at, held, now)
		next = opened["next"]
		played += int(opened["played"])
		if opened.has("failed"):
			until_failed = opened["failed"]
			waiting = opened["item"]
			stopped = "until"
		while stopped.is_empty():
			await tree.physics_frame
			stopped = _why_stop(tree)
			if not stopped.is_empty():
				break
			if _frame_held():
				continue
			_note_dropped(held, let_go, "at_tick", ticks)
			game["ms"] += _agent.get_physics_process_delta_time() * 1000.0
			if tracker != null:
				tracker.look(int(now.call()))
			if waiting != null:
				var state: Variant = _barrier(waiting, waiting_since, now, held)
				if Codec.is_error(state):
					until_failed = state
					stopped = "until"
					break
				if state == "":
					ticks += 1
					continue
				if state != "held":
					waiting_end = state
					stopped = "until"
					break
				_record_barrier(waiting, waiting_since, false, waited_for, steered, now)
				if bool(waiting["fast"]):
					_pace(pace, false, int(waiting["step"]), ticks)
				waiting = null
			var sent := false
			while next < timeline.size() and int(timeline[next][0]) <= at:
				var item: Variant = timeline[next][2]
				next += 1
				if item is InputEvent:
					_send(item, held)
					played += 1
					sent = true
					continue
				if (item as Dictionary).has("pace"):
					_pace(pace, bool(item["pace"]), int(item["step"]), ticks)
					continue
				# What this tick has so far goes in before a steer presses its own.
				if sent:
					Input.flush_buffered_events()
					sent = false
				var since: int = now.call()
				var state_now: Variant = _barrier(item, since, now, held)
				if Codec.is_error(state_now):
					until_failed = state_now
					waiting = item
					break
				if state_now == "held":
					_record_barrier(item, since, true, waited_for, steered, now)
					continue
				waiting = item
				waiting_since = since
				if state_now != "":
					waiting_end = state_now
				elif bool(item["fast"]):
					_pace(pace, true, int(item["step"]), ticks)
				break
			# Buffered input reaches the game at the next frame's start;
			# flushed here, this tick's physics reads it.
			if sent:
				Input.flush_buffered_events()
			if until_failed != null or not waiting_end.is_empty():
				stopped = "until"
				break
			ticks += 1
			if waiting == null:
				at += 1
				if next >= timeline.size() and at > end_tick:
					break
				# What the next tick opens with goes in as this one ends.
				if next < timeline.size() and int(timeline[next][0]) <= at:
					await tick_end.ended
					stopped = _why_stop(tree)
					if not stopped.is_empty():
						break
					if not _frame_held():
						opened = _open_tick(timeline, next, at, held, now)
						next = opened["next"]
						played += int(opened["played"])
						if opened.has("failed"):
							until_failed = opened["failed"]
							waiting = opened["item"]
							stopped = "until"
							break
		tick_end.queue_free()
	else:
		# The timeline's clock stands still while a barrier waits or steers:
		# `offset` is the time it stood. A steer is looked at every physics
		# tick, an until every frame.
		var offset := 0
		for timed in timeline:
			while Time.get_ticks_msec() - started - offset < int(timed[0]):
				await tree.process_frame
				stopped = _why_stop(tree)
				if not stopped.is_empty():
					break
				_note_dropped(held, let_go, "at_ms", Time.get_ticks_msec() - started - offset)
				if tracker != null:
					tracker.look(int(now.call()))
			if not stopped.is_empty():
				break
			var item: Variant = timed[2]
			if item is InputEvent:
				_send(item, held)
				played += 1
				continue
			var since: int = now.call()
			var state: Variant = _barrier(item, since, now, held)
			var already: bool = state is String and state == "held"
			while state is String and state == "":
				if (item as Dictionary).has("steer"):
					await tree.physics_frame
				else:
					await tree.process_frame
				stopped = _why_stop(tree)
				if not stopped.is_empty():
					break
				_note_dropped(held, let_go, "at_ms", since - started - offset)
				if tracker != null:
					tracker.look(int(now.call()))
				state = _barrier(item, since, now, held)
			if not stopped.is_empty():
				break
			if Codec.is_error(state):
				until_failed = state
				waiting = item
				stopped = "until"
				break
			if state != "held":
				waiting = item
				waiting_since = since
				waiting_end = state
				stopped = "until"
				break
			_record_barrier(item, since, already, waited_for, steered, now)
			offset += Time.get_ticks_msec() - since
		if stopped.is_empty():
			var end_ms := cursor + wait_after
			while Time.get_ticks_msec() - started - offset < end_ms:
				await tree.process_frame
				stopped = _why_stop(tree)
				if not stopped.is_empty():
					break
				_note_dropped(held, let_go, "at_ms", Time.get_ticks_msec() - started - offset)
	_end_pace(pace, ticks)
	if exits != null:
		exits.agent_input(false)
	for record in records:
		record.release()
	if tracker != null:
		tracker.release()
	var timed: Variant = stats.span_end(stats_span) if stats_span != null else null
	var recorded: Variant = audio.span_end(audio_span) if audio_span != null else null
	if recorded != null and not stopped.is_empty():
		# A timeline that did not finish answers with why, and no recording.
		audio.forget(recorded)
		recorded = null
	_let_go(held)
	_running.erase(running)
	_stop_watching()
	var heard: Variant = signals.end() if signals != null else null
	_release(untils, null)
	# Back on the agent's pause, unless the creator took the game: the frame
	# the input left is held for the picture and whatever is asked next.
	if lifts and stopped != "creator":
		await time.hold_again()
	var duration_ms := Time.get_ticks_msec() - started
	var seconds := duration_ms / 1000.0
	var samples: Variant = null
	if sampler != null:
		if stopped.is_empty() and not sampler.done:
			# A window sized for the longest the untils could wait ends with
			# the timeline.
			if sample_for_timeline and not untils.is_empty():
				sampler.stop("")
			else:
				await sampler.finished
		samples = reader.sample_end(sampler)
	var readings := " The readings stopped with it." if sampler != null else ""
	if stopped == "creator":
		return _agent.failure("creator_took_over", "The creator pressed %s at %.1f s; stopped after %d of %d events and let go of everything held.%s The game is theirs now: send no more input, and tell them what you were checking." % [_taken_over_by, seconds, played, event_count, readings])
	if stopped == "paused":
		return _agent.failure("game_paused", "%s Stopped after %d of %d events at %.1f s and let go of everything held.%s" % [paused_words(_agent), played, event_count, seconds, readings])
	if stopped == "until":
		var after := "Stopped after %d of %d events at %.1f s and let go of everything held.%s" % [played, event_count, seconds, readings]
		if until_failed != null:
			var body: Dictionary = Codec.error_body(until_failed)
			var failed_at := "set" if (waiting as Dictionary).has("set") else "until"
			return _agent.failure(str(body["code"]), "Step %d's %s: %s %s" % [waiting["step"], failed_at, body["message"], after])
		if (waiting as Dictionary).has("pointer"):
			return _agent.failure(waiting_end if waiting_end == "ambiguous" else "not_found", "Step %d's %s: %s %s" % [waiting["step"], _pointer_name(waiting["pointer"]), _pointer_words(waiting["pointer"], waiting_end), after])
		if (waiting as Dictionary).has("steer"):
			var steer: Object = waiting["steer"]
			if waiting_end == "gone":
				return _agent.failure("not_found", "Step %d's %s: %s left the scene tree while it steered. %s" % [waiting["step"], steer.kind, steer.asked, after])
			return _agent.failure("not_reached", "Step %d: %s %s" % [waiting["step"], steer.not_reached_words(), after])
		var condition: Object = waiting["until"]
		return _agent.failure("condition_not_met", "Step %d's until: %s %s" % [waiting["step"], condition.not_met_words(int(now.call()) - waiting_since), after])
	# Every event the timeline sent: its own, and each pointer step's moves and
	# presses.
	var sent := played
	for item in untils:
		if (item as Dictionary).has("pointer"):
			sent += int(item["pointer"].get("sent", 0))
	var answer := {"events": sent, "duration_ms": duration_ms}
	if on_ticks:
		answer["ticks"] = ticks
	if not (pace["spans"] as Array).is_empty():
		answer["fast"] = pace["spans"]
	if timed != null:
		answer["stats"] = timed
	if recorded != null:
		answer["audio"] = recorded
	if not (let_go["dropped"] as Array).is_empty():
		answer["dropped"] = let_go["dropped"]
	if not waited_for.is_empty():
		answer["until"] = waited_for
	var clicked := []
	var paths := []
	for item in untils:
		if not (item as Dictionary).has("pointer"):
			continue
		var pointer: Dictionary = item["pointer"]
		if pointer["kind"] == "click" and pointer["phase"] == "done" and pointer.has("hit"):
			var hit: Dictionary = pointer["hit"]
			hit["step"] = item["step"]
			clicked.append(hit)
		if pointer.has("record"):
			var record: Dictionary = pointer["record"]
			record["step"] = item["step"]
			paths.append(record)
	if not clicked.is_empty():
		answer["clicked"] = clicked
	if not paths.is_empty():
		answer["paths"] = paths
	var verified := []
	for record in records:
		if record.phase == "done":
			verified.append(record.facts)
	if not verified.is_empty():
		answer["verify"] = verified
	# Every address the game handed out while the timeline played, whether or
	# not a press was verified: a test never opens a real page.
	if exits != null:
		var handed: Array = exits.captured_since(started)
		if not handed.is_empty():
			answer["exits"] = handed
	var set_done := []
	for item in sets:
		if (item["set"] as Dictionary).has("done"):
			set_done.append(item["set"]["done"])
	if not set_done.is_empty():
		answer["sets"] = set_done
	if not steered.is_empty():
		answer["steered"] = steered
	if heard != null:
		answer["signals"] = heard
	# The moments the timeline started at (its ms 0) and ended at, after its
	# wait and the pause coming back; a picture names its own frame.
	if time != null:
		answer["from"] = began
		answer["at"] = time.stamp()
	if lifts:
		answer["paused_again"] = time.tick()
	if samples != null:
		answer["samples"] = samples
	if bool(params.get("screenshot", false)):
		var pictures: Object = _agent.handler("see")
		if pictures == null:
			answer["picture_missing"] = "This game has no picture handler staged."
		else:
			var picture: Variant = await pictures.screenshot(clampi(int(params.get("max_size", 1280)), 64, 1920))
			answer["picture"] = picture
	return answer


## Sends what the timeline's tick `at` opens with, before that tick begins:
## its input events and its set steps, in order, up to the first step that
## waits (an until, a steer, a click, a path) or changes the pace, which the tick
## itself looks at as it begins.
##
## Godot gives input that arrives inside a physics tick to the next one:
## `is_action_just_pressed` reads true on the tick after the press went in.
## So input for a tick goes in as the tick before it ends, once every node
## has had its `_physics_process`, the way a key pressed between two ticks
## arrives, and the game reads it pressed and just pressed on its own tick.
## A set step beside it lands with it, with no tick of the game between.
##
## Answers `{next, played}`: the timeline's next item and the events sent;
## with `failed` and `item` when a set step could not set.
func _open_tick(timeline: Array, next: int, at: int, held: Dictionary, now: Callable) -> Dictionary:
	var out := {"next": next, "played": 0}
	var sent := false
	while next < timeline.size() and int(timeline[next][0]) <= at:
		var item: Variant = timeline[next][2]
		if item is InputEvent:
			_send(item, held)
			out["played"] = int(out["played"]) + 1
			sent = true
			next += 1
			continue
		if not (item as Dictionary).has("set"):
			break
		# What went in before the set is in the game before it.
		if sent:
			Input.flush_buffered_events()
			sent = false
		next += 1
		var done: Variant = _barrier(item, int(now.call()), now, held)
		if Codec.is_error(done):
			out["failed"] = done
			out["item"] = item
			break
	if sent:
		Input.flush_buffered_events()
	out["next"] = next
	return out


## Takes off every connection a timeline made: its until steps', and its
## signal watches'.
func _release(untils: Array, signals: Object) -> void:
	for waiting in untils:
		if (waiting as Dictionary).has("pointer"):
			continue
		(waiting["until"] if (waiting as Dictionary).has("until") else waiting["steer"]).release()
	if signals != null:
		signals.end()


## One look at a barrier, as a frame or tick begins: "held" once its until
## holds or its steer arrived, "" while it waits or steers, "timeout" for an
## until that ran out, "not_reached" or "gone" for a steer that did not
## arrive, or the error value of an until that cannot be read. A steer
## presses this tick's actions as it is looked at. `now` is the timeline's
## clock for waits.
func _barrier(item: Dictionary, since: int, now: Callable, held: Dictionary) -> Variant:
	if item.has("set"):
		# Done where it stands: it never waits.
		var done: Variant = item["set"]["reader"].set_properties(item["set"]["spec"])
		if Codec.is_error(done):
			return done
		var time: Object = _agent.handler("time")
		if time != null:
			done["at"] = time.stamp()
		done["step"] = item["step"]
		item["set"]["done"] = done
		return "held"
	if item.has("pointer"):
		var pointed := _pointer_look(item["pointer"], now, held)
		return "held" if pointed == "done" else pointed
	if item.has("verify_before"):
		return _verify_before_look(item["verify_before"], int(now.call()))
	if item.has("verify_after"):
		var record: Object = item["verify_after"]
		if record.phase == "before":
			record.begin_after(int(now.call()))
		return "held" if record.settle(int(now.call())) else ""
	if item.has("steer"):
		var state: String = item["steer"].tick()
		return "held" if state == "arrived" else state
	var holds: Variant = item["until"].check()
	if Codec.is_error(holds):
		return holds
	if holds:
		return "held"
	if int(now.call()) - since >= item["until"].wait_ms:
		return "timeout"
	return ""


## One look before a verified key, action or mouse button press goes in:
## the baseline for BASELINE_MS, then the screen at the press (the control
## under the cursor for a mouse button, the focused one otherwise), and its
## picture when one was asked. "held" once the press may go in.
func _verify_before_look(record: Object, at: int) -> String:
	# A move that takes the cursor to where a mouse button presses reaches
	# the game before the screen is read.
	Input.flush_buffered_events()
	if record.phase == "idle":
		record.begin(at)
		return ""
	if record.phase == "baseline":
		if at - int(record.began) < Verify.BASELINE_MS:
			return ""
		if record.kind == "mouse":
			var reached := _press_at_cursor(_agent.handler("tree"))
			record.take_before(reached.get("control"), {}, at, str(reached.get("missed", "")))
		else:
			record.take_before(_agent.get_viewport().gui_get_focus_owner(), {}, at)
	if not record.before_ready():
		return ""
	record.pressed()
	return "held"


## Keeps what a barrier that held says: an until's in `waited_for`, a steer's
## in `steered`.
func _record_barrier(item: Dictionary, since: int, already: bool, waited_for: Array, steered: Array, now: Callable) -> void:
	# A pointer keeps what it hit and crossed on itself, a set what it set and
	# a verified press its record; the answer gathers them.
	if item.has("pointer") or item.has("set") or item.has("verify_before") or item.has("verify_after"):
		return
	if item.has("steer"):
		var facts: Dictionary = item["steer"].facts()
		facts["step"] = item["step"]
		var time: Object = _agent.handler("time")
		if time != null:
			facts["at"] = time.stamp()
		steered.append(facts)
		return
	waited_for.append(_held_facts(item, since, already, now))


## A pointer step as it starts: a click, a drag, or a move_to that finds its
## target or travels a path, `{kind, aims, leg, reader, phase, since, wait_ms,
## button, hand}`; or the words for what is wrong with it. `hand` is the path's
## options, null for a step that jumps.
func _pointer_for(step: Dictionary, n: int, hand: Variant, reader: Object) -> Variant:
	var kind := "click" if step.has("click") else "drag" if step.has("drag") else "move_to"
	var asked := {}
	var aims := []
	if kind == "click":
		var problem := _target_problem(step["click"], "Step %d's click" % n, ["button", "timeout_ms"])
		if not problem.is_empty():
			return problem
		asked = step["click"]
		aims = [asked]
	elif kind == "drag":
		var example := "{\"drag\": {\"from\": {\"text\": \"Crate\"}, \"to\": {\"node\": \"Shelf/Slot2\"}}}"
		if not (step["drag"] is Dictionary) or not (step["drag"] as Dictionary).has("from") or not (step["drag"] as Dictionary).has("to"):
			return "Step %d's drag names what it picks up and where it drops it, each a node, a text or a position as a click takes them, such as %s." % [n, example]
		asked = step["drag"]
		for key in asked:
			if not key in ["from", "to", "button", "timeout_ms"]:
				return "Step %d's drag takes from, to, button and timeout_ms, not %s; such as %s." % [n, key, example]
		for end in ["from", "to"]:
			var problem := _target_problem(asked[end], "Step %d's drag %s" % [n, end], [])
			if not problem.is_empty():
				return problem
			aims.append(asked[end])
		# A drag is the travel between its ends, so it always travels.
		if hand == null:
			hand = {"dwell_ms": Path.DWELL_DEFAULT_MS}
	else:
		var to: Variant = step["move_to"]
		if to is Array:
			if _position(to) is String:
				return "Step %d's move_to is [x, y] in the game's view, or a target as a click takes one, such as {\"text\": \"Start\"}." % n
			aims = [{"position": to}]
		else:
			var problem := _target_problem(to, "Step %d's move_to" % n, ["timeout_ms"])
			if not problem.is_empty():
				return problem
			asked = to
			aims = [to]
	if asked.has("button") and not MOUSE_BUTTONS.has(str(asked["button"])):
		return "Step %d's %s button is one of %s." % [n, kind, ", ".join(MOUSE_BUTTONS.keys())]
	if asked.has("timeout_ms") and not (asked["timeout_ms"] is int or asked["timeout_ms"] is float):
		return "Step %d's %s timeout_ms is a number of milliseconds." % [n, kind]
	return {
		"kind": kind,
		"aims": aims,
		"leg": 0,
		"reader": reader,
		"phase": "find",
		"since": -1,
		"wait_ms": clampi(int(asked.get("timeout_ms", CLICK_WAIT_DEFAULT_MS)), 100, CLICK_WAIT_MOST_MS),
		"button": MOUSE_BUTTONS[str(asked.get("button", "left"))],
		"hand": hand,
	}


## What is wrong with a target a click, a move_to or a drag's end names, or
## "". `also` are the other keys it may carry.
func _target_problem(spec: Variant, named: String, also: Array) -> String:
	var example := "{\"text\": \"Start\"}, {\"node\": \"Menu/StartButton\"} or {\"position\": [640, 360]}"
	if not (spec is Dictionary):
		return "%s is an object, such as %s." % [named, example]
	var asked: Dictionary = spec
	var ways := int(asked.has("node")) + int(asked.has("text")) + int(asked.has("position"))
	if ways != 1:
		return "%s names its target by node, by text or by position, one of them, such as %s." % [named, example]
	for key in asked:
		if not key in ["node", "text", "position"] and not key in also:
			return "%s takes node, text or position%s, not %s." % [named, _also_words(also), key]
	if asked.has("position"):
		if _position(asked["position"]) is String:
			return "%s position is [x, y] in the game's view, the pixels of a picture at scale 1, such as [640, 360]." % named
	elif str(asked.get("node", asked.get("text", ""))).strip_edges().is_empty():
		return "%s names its target with an empty string." % named
	return ""


static func _also_words(also: Array) -> String:
	var words := ""
	for other in also:
		words += ", " + str(other)
	return words


## The most a pointer step may hold the timeline: its finds and its travel.
func _pointer_budget_ms(pointer: Dictionary) -> int:
	var legs: int = (pointer["aims"] as Array).size()
	var budget := int(pointer["wait_ms"]) * legs
	var hand: Variant = pointer["hand"]
	if hand != null:
		var travel := int((hand as Dictionary).get("ms", Path.FITTS_MOST_MS))
		budget += legs * (travel + 2 * int(hand["dwell_ms"])) + DEFAULT_HOLD_MS
	return budget


## One look at a pointer step, as a tick or frame begins: "" while it waits for
## its target, travels, rests, holds the button or, verified, waits for the
## screen to settle; "done" once it has let go or arrived and settled,
## "not_found" when its target was not on screen in time, "not_clickable" for a
## node that is not drawn, "ambiguous" when the text means several. A phase
## that ends on a look hands on to the next in the same look, so a dwell of 0
## presses on the frame the path arrives.
func _pointer_look(pointer: Dictionary, now: Callable, held: Dictionary) -> String:
	var at := int(now.call())
	var hand: Variant = pointer["hand"]
	var record: Object = pointer.get("verify")
	for _turn in 8:
		match str(pointer["phase"]):
			"find":
				var found := _pointer_find(pointer, at)
				if found != "found":
					return found
				if hand == null:
					# Jumps there and, for a click, presses on the same look; a
					# verified one rests BASELINE_MS first, for its record.
					_move_cursor(pointer["target"], held, 0.0)
					pointer["sent"] = int(pointer.get("sent", 0)) + 1
					if pointer["kind"] == "move_to":
						pointer["phase"] = "done"
						return "done"
					if record != null:
						pointer["phase"] = "arrived"
						pointer["arrived_at"] = at
						continue
					_pointer_button(pointer, true, held)
					pointer["phase"] = "pressed"
					pointer["pressed_at"] = at
					return ""
				_pointer_set_out(pointer, at)
				pointer["phase"] = "travel"
				if float(pointer["plan"]["ms"]) > 0.0:
					return ""
			"travel":
				var plan: Dictionary = pointer["plan"]
				var elapsed := float(at - int(pointer["began"]))
				# On a millisecond clock a run that draws far more frames than a
				# display shows (one with no window) moves no more often than a
				# fast display draws.
				if not bool(pointer["on_ticks"]) and elapsed < float(plan["ms"]) and at - int(pointer["moved_at"]) < PATH_MOVE_GAP_MS:
					return ""
				var to := Path.position_at(plan, elapsed)
				if to != _cursor():
					_move_cursor(to, held, float(at - int(pointer["moved_at"])))
					pointer["moved_at"] = at
					pointer["events"] = int(pointer["events"]) + 1
					pointer["sent"] = int(pointer.get("sent", 0)) + 1
				_pointer_hover(pointer, at)
				if elapsed < float(plan["ms"]):
					return ""
				pointer["phase"] = "arrived"
				pointer["arrived_at"] = at
			"arrived":
				if pointer["kind"] == "move_to":
					pointer["phase"] = "done"
					_pointer_finish(pointer)
					return "done"
				var grab: bool = pointer["kind"] != "drag" or int(pointer["leg"]) == 0
				# The rest on the target is the record's baseline.
				if record != null and grab:
					record.begin(at)
				var dwell: int = int(hand["dwell_ms"]) if hand != null else Verify.BASELINE_MS
				if at - int(pointer["arrived_at"]) < dwell:
					return ""
				if not grab:
					# The drop: the button goes up over the target.
					_pointer_button(pointer, false, held)
					_pointer_hover(pointer, at)
					var outcome: Dictionary = pointer["drag"]
					outcome["dropped"] = bool(outcome["started"]) and _agent.get_viewport().gui_is_drag_successful()
					_pointer_finish(pointer)
					if record != null:
						record.begin_after(at)
						pointer["phase"] = "settle"
						continue
					pointer["phase"] = "done"
					return "done"
				if record != null:
					if record.phase == "baseline":
						var reached := _press_at_cursor(pointer["reader"])
						record.take_before(reached.get("control"), pointer.get("selection", {}), at, str(reached.get("missed", "")))
					if not record.before_ready():
						return ""
					record.pressed()
				_pointer_button(pointer, true, held)
				_pointer_hover(pointer, at)
				pointer["phase"] = "pressed" if pointer["kind"] == "click" else "grabbed"
				pointer["pressed_at"] = at
				return ""
			"pressed":
				# A hand holds a click about as long as a key's default hold; a
				# jump lets go on the next look.
				if hand != null and at - int(pointer["pressed_at"]) < DEFAULT_HOLD_MS:
					return ""
				_pointer_button(pointer, false, held)
				if hand != null:
					_pointer_hover(pointer, at)
					_pointer_finish(pointer)
				if record != null:
					record.begin_after(at)
					pointer["phase"] = "settle"
					return ""
				pointer["phase"] = "done"
				return "done"
			"grabbed":
				# Rests on what it picked up, then carries it to the drop.
				if at - int(pointer["pressed_at"]) < int(hand["dwell_ms"]):
					return ""
				pointer["leg"] = 1
				pointer["since"] = -1
				pointer["phase"] = "find"
			"settle":
				if not record.settle(at):
					return ""
				pointer["phase"] = "done"
				return "done"
			_:
				return "done"
	return ""


## Where a press at the cursor goes now, routed as the engine routes one (the
## tree handler's press_target), which holds when the game has just freed the
## Control Godot hovered and the hover is empty until the mouse moves again:
## `{control}`, or `{missed}`, the words for why no Control takes it.
func _press_at_cursor(reader: Object) -> Dictionary:
	var at := _cursor()
	var target: Dictionary = reader.press_target(at)
	if target.get("control") != null:
		return {"control": target["control"]}
	var point := "[%d, %d]" % [roundi(at.x), roundi(at.y)]
	if target.get("blocked_by") != null:
		return {"missed": "The exclusive window %s keeps a press at %s from the Controls behind it." % [(target["blocked_by"] as Node).get_path(), point]}
	if target.get("window") != null:
		if target.get("frame", false):
			return {"missed": "A press at %s lands on the title bar or border of the window %s, on no Control." % [point, (target["window"] as Node).get_path()]}
		return {"missed": "No Control of the window %s takes a press at %s." % [(target["window"] as Node).get_path(), point]}
	return {"missed": "No Control takes a press at %s; it reaches the game's _input and _unhandled_input only." % point}


## Looks for the target of the pointer's leg now: "found" with `target` (the
## point in the game's view), `node` and `rect` kept on the pointer, or what
## the look answers while it is not there.
func _pointer_find(pointer: Dictionary, at: int) -> String:
	if int(pointer["since"]) < 0:
		pointer["since"] = at
	var aim: Variant = _target_aim(pointer["aims"][int(pointer["leg"])], pointer["reader"])
	if aim is Dictionary and (aim as Dictionary).has("candidates"):
		pointer["candidates"] = aim["candidates"]
		return "ambiguous"
	if aim == null or (aim as Dictionary).has("why"):
		pointer["why"] = str(aim["why"]) if aim != null else ""
		if aim != null and bool((aim as Dictionary).get("final", false)):
			return "not_clickable"
		return "not_found" if at - int(pointer["since"]) >= int(pointer["wait_ms"]) else ""
	pointer["target"] = aim["at"]
	pointer["node"] = aim.get("node")
	pointer["rect"] = aim.get("rect")
	# The game may free the node before the press, so its path is kept too.
	pointer["node_path"] = str((aim["node"] as Node).get_path()) if aim.get("node") != null else ""
	return "found"


## Plans the travel from where the cursor is to the leg's target, and starts
## watching Godot's hover for the step as its first leg sets out.
func _pointer_set_out(pointer: Dictionary, at: int) -> void:
	var target: Vector2 = pointer["target"]
	var from := _cursor()
	var rect: Variant = pointer["rect"]
	var width := Path.width_along(rect, target - from) if rect is Rect2 else Path.POINT_WIDTH
	var plan := Path.plan(from, target, width, pointer["hand"])
	pointer["plan"] = plan
	pointer["began"] = at
	pointer["moved_at"] = at
	if not pointer.has("hover"):
		pointer["hover"] = Path.Hover.new(_agent, pointer["reader"], at)
		pointer["events"] = 0
		# A verified press knows what it is about as its path sets out.
		if pointer.get("verify") != null and pointer.get("tracker") != null:
			pointer["selection"] = pointer["tracker"].selection(_held_node(pointer))
		var time: Object = _agent.handler("time")
		pointer["record"] = {
			"kind": pointer["kind"],
			"legs": [],
			"dwell_ms": int(pointer["hand"]["dwell_ms"]),
			"began": time.stamp() if time != null else null,
		}
		if pointer["kind"] == "drag":
			pointer["drag"] = {"started": false, "dropped": false}
	var leg := Path.plan_facts(plan)
	if not str(pointer.get("node_path", "")).is_empty():
		leg["target"] = pointer["node_path"]
	(pointer["record"]["legs"] as Array).append(leg)


## The node the pointer's leg aims at, while it lives; null for a position,
## or once the game has freed it.
static func _held_node(pointer: Dictionary) -> Node:
	var node: Variant = pointer.get("node")
	return node if is_instance_valid(node) else null


## Reads Godot's hover after a move or a press, `at` on the timeline's clock,
## and while a drag carries, whether Godot has started a GUI drag.
func _pointer_hover(pointer: Dictionary, at: int) -> void:
	if not pointer.has("hover"):
		return
	pointer["hover"].look(at)
	if pointer.get("tracker") != null:
		pointer["tracker"].look(at)
	if pointer["kind"] == "drag" and int(pointer["leg"]) == 1 and _agent.get_viewport().gui_is_dragging():
		pointer["drag"]["started"] = true


## Puts what the path saw on its record: the motion events, each crossing, a
## drag's outcome, and why Godot hovered nothing when it did not.
func _pointer_finish(pointer: Dictionary) -> void:
	if not pointer.has("record"):
		return
	var record: Dictionary = pointer["record"]
	var hover: Object = pointer["hover"]
	record["events"] = int(pointer["events"])
	record["crossed"] = hover.facts()
	if not hover.seen:
		record["hover"] = _no_hover_words(pointer)
	if pointer.has("drag"):
		record["drag"] = pointer["drag"]


## Why Godot hovered no Control while a path played, from what this run is.
func _no_hover_words(pointer: Dictionary) -> String:
	var root := _agent.get_tree().root
	var view := root.get_visible_rect()
	var target: Vector2 = pointer["target"]
	if DisplayServer.get_name() == "headless" and not view.has_point(target):
		return "Godot hovered no Control on this path. This run has no window, and its view is %d x %d (the game's stretch mode is off), so nothing past that is under the cursor. Play it, or run it with flockbay_run_headless {draw: true}, to read hover." % [roundi(view.size.x), roundi(view.size.y)]
	if not root.gui_embed_subwindows and DisplayServer.get_name() != "headless":
		return "Godot hovered no Control on this path. The game turns display/window/subwindows/embed_subwindows off, so Godot takes hover from the real mouse over its window, which a played path does not move."
	return "Godot hovered no Control on this path: none of the Controls under it takes the mouse (their mouse_filter is Ignore), or none is there."


## Presses (`down`) or lets go of the pointer's button where the cursor is,
## and keeps what a click hit as it presses: the node it aimed at (found again
## by the step's target when the game freed the one found as it set out), and
## the Control the engine routes the press to, read just before it goes in.
func _pointer_button(pointer: Dictionary, down: bool, held: Dictionary) -> void:
	var target: Node = _held_node(pointer)
	var gone := ""
	if target == null and not str(pointer.get("node_path", "")).is_empty():
		var again: Variant = _target_aim(pointer["aims"][int(pointer["leg"])], pointer["reader"])
		if again is Dictionary and (again as Dictionary).get("node") is Node:
			target = again["node"]
		else:
			gone = str(pointer["node_path"])
	var under: Control = _press_at_cursor(pointer["reader"]).get("control")
	var event := InputEventMouseButton.new()
	event.button_index = int(pointer["button"]) as MouseButton
	event.pressed = down
	event.set_meta(AT_CURSOR_META, true)
	event.set_meta(MARK, true)
	_send(event, held)
	Input.flush_buffered_events()
	pointer["sent"] = int(pointer.get("sent", 0)) + 1
	if pointer["kind"] == "drag":
		# What takes the button as it goes down and up.
		var named: Node = under if under != null else target
		if named != null:
			pointer["drag"]["from" if down else "to"] = str(named.get_path())
		return
	if not down:
		return
	var at := _cursor()
	var hit := {"at": [roundi(at.x), roundi(at.y)]}
	if target != null:
		hit["path"] = str(target.get_path())
		hit["class"] = target.get_class()
		if target is Control:
			var text: String = pointer["reader"].ui_text(target)
			if not text.is_empty():
				hit["text"] = text.left(80)
	elif not gone.is_empty():
		# The node it aimed at left the scene tree before the press, and
		# nothing the step names is there now.
		hit["gone"] = gone
	if under != null and under != target:
		hit["under"] = str(under.get_path())
	pointer["hit"] = hit


## Where a target is now: `{at, node?, rect?}` in the game's view;
## `{candidates}` when its text means several controls; `{why, final?}` when
## its node is not on screen now (or, `final`, never is); null while no node or
## control it names is there.
func _target_aim(spec: Dictionary, reader: Object) -> Variant:
	if spec.has("position"):
		return {"at": _position(spec["position"])}
	if spec.has("text"):
		var matches: Array = reader.ui_find_by_text(str(spec["text"]))
		if matches.is_empty():
			return null
		if matches.size() > 1:
			return {"candidates": matches}
		return _aim_at(matches[0], reader)
	var found: Node = reader.node_named(str(spec["node"]))
	if found == null:
		var searched: Variant = reader.resolve_node(str(spec["node"]))
		if not Codec.is_error(searched):
			found = searched
	if found == null:
		return null
	return _aim_at(found, reader)


## Where a node is drawn in the game's view: a Control's centre, another 2D
## node's origin through every canvas transform above it, a 3D node's origin
## (a visual's bounding box centre) through its viewport's current Camera3D,
## each carried out of a SubViewport through the container that shows it, or
## out of an embedded Window through its place. Or why it is not on screen.
func _aim_at(node: Node, reader: Object) -> Dictionary:
	var point := Vector2.ZERO
	var rect: Variant = null
	if node is CanvasItem:
		if not (node as CanvasItem).is_visible_in_tree():
			return {"why": "it is hidden"}
		if node is Control:
			rect = reader.ui_rect(node)
			point = (rect as Rect2).get_center()
		else:
			point = (node as CanvasItem).get_global_transform_with_canvas().origin
	elif node is Node3D:
		var spatial := node as Node3D
		if not spatial.is_visible_in_tree():
			return {"why": "it is hidden"}
		var camera := spatial.get_viewport().get_camera_3d()
		if camera == null:
			return {"why": "its viewport has no current Camera3D to see it through"}
		var where := spatial.global_position
		if spatial is VisualInstance3D:
			where = spatial.global_transform * (spatial as VisualInstance3D).get_aabb().get_center()
		if camera.is_position_behind(where):
			return {"why": "it is behind the camera %s" % camera.get_path()}
		point = camera.unproject_position(where)
	else:
		return {"why": "it is a %s, which is not drawn, so it has no place on screen" % node.get_class(), "final": true}
	var at: Variant = _into_view(node.get_viewport(), point)
	if at == null:
		return {"why": "it is drawn in a viewport that no SubViewportContainer or embedded Window shows on screen"}
	# A run with no window has a view nobody sees (64 x 64 on 4.7.2), and its
	# input reaches nodes outside it all the same.
	var view := Rect2(Vector2.ZERO, _agent.get_viewport().get_visible_rect().size)
	if DisplayServer.get_name() != "headless" and not view.has_point(at):
		return {"why": "it is outside the game's view, at [%d, %d] of %d x %d" % [roundi((at as Vector2).x), roundi((at as Vector2).y), roundi(view.size.x), roundi(view.size.y)]}
	var aim := {"at": at, "node": node}
	if rect != null:
		aim["rect"] = Rect2((at as Vector2) - (rect as Rect2).size / 2.0, (rect as Rect2).size)
	return aim


## A point of a viewport in the game's own view: through each
## SubViewportContainer that shows it, scaled when the container stretches it,
## and through each embedded Window's place and its own scale. Null for a
## viewport that is shown no such way (a Window the OS draws apart, a
## SubViewport drawn as a texture).
func _into_view(viewport: Viewport, point: Vector2) -> Variant:
	var root := _agent.get_viewport()
	var at := point
	var view := viewport
	while view != root:
		if view is Window:
			var window := view as Window
			if not window.is_embedded() or window.get_parent() == null:
				return null
			at = Vector2(window.position) + window.get_final_transform() * at
			view = window.get_parent().get_viewport()
			continue
		if not (view is SubViewport):
			return null
		var container := view.get_parent() as SubViewportContainer
		if container == null:
			return null
		var size := Vector2((view as SubViewport).size)
		if size.x <= 0.0 or size.y <= 0.0:
			return null
		var scale := container.size / size if container.stretch else Vector2.ONE
		at = container.get_global_transform_with_canvas() * (at * scale)
		view = container.get_viewport()
	return at


## The step's name for what a pointer was doing, as its failure says it.
static func _pointer_name(pointer: Dictionary) -> String:
	if pointer["kind"] == "drag":
		return "drag %s" % ("to" if int(pointer["leg"]) == 1 else "from")
	return str(pointer["kind"])


## Why a pointer step did not happen, in words.
func _pointer_words(pointer: Dictionary, why: String) -> String:
	var spec: Dictionary = pointer["aims"][int(pointer["leg"])]
	var named: String = ("the node %s" % spec["node"]) if spec.has("node") else ("a control showing \"%s\"" % spec["text"])
	var capital: String = named.substr(0, 1).to_upper() + named.substr(1)
	if why == "ambiguous":
		var candidates := PackedStringArray()
		for control in (pointer.get("candidates", []) as Array).slice(0, 8):
			candidates.append("%s (\"%s\")" % [str((control as Control).get_path()), str(pointer["reader"].ui_text(control)).left(40)])
		return "%d controls match %s: %s. Name one by its node, or by text only one of them shows." % [(pointer.get("candidates", []) as Array).size(), named, ", ".join(candidates)]
	var reason := str(pointer.get("why", ""))
	var instead := " To click a point of the game's view, press {\"key\": \"Mouse Left\", \"position\": [x, y]}."
	if why == "not_clickable":
		return "%s cannot be pointed at: %s. Name a node that is drawn (a Control, a 2D or a 3D node).%s" % [capital, reason, instead]
	if not reason.is_empty():
		var listing := " flockbay_game_ui lists the controls showing." if reason == "it is hidden" else instead
		return "%s was not on screen in %.1f s: %s.%s" % [capital, int(pointer["wait_ms"]) / 1000.0, reason, listing]
	return "%s was not shown in %.1f s. flockbay_game_ui lists the controls showing." % [capital, int(pointer["wait_ms"]) / 1000.0]


## Opens (`faster`) or closes one fast span while a devlog capture films: the
## first open runs the game FAST_SCALE physics steps to a drawn frame, each
## step as long as the game's own, and the last close puts the engine back.
## Each span keeps its ticks and its seconds in the clip. Not filming, nothing.
func _pace(pace: Dictionary, faster: bool, step: int, tick: int) -> void:
	if _filming_fps <= 0:
		return
	if faster:
		pace["depth"] = int(pace["depth"]) + 1
		if int(pace["depth"]) > 1:
			return
		pace["base"] = {"tps": Engine.physics_ticks_per_second, "steps": Engine.max_physics_steps_per_frame, "scale": Engine.time_scale}
		Engine.physics_ticks_per_second = Engine.physics_ticks_per_second * FAST_SCALE
		# Every step a filmed frame now holds, so none is dropped.
		Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, ceili(float(Engine.physics_ticks_per_second) / _filming_fps))
		Engine.time_scale = Engine.time_scale * FAST_SCALE
		(pace["spans"] as Array).append({"step": step, "from_tick": tick, "clip_from": _clip_seconds()})
		return
	if int(pace["depth"]) == 0:
		return
	pace["depth"] = int(pace["depth"]) - 1
	if int(pace["depth"]) > 0:
		return
	var base: Dictionary = pace["base"]
	Engine.physics_ticks_per_second = int(base["tps"])
	Engine.max_physics_steps_per_frame = int(base["steps"])
	Engine.time_scale = float(base["scale"])
	var span: Dictionary = (pace["spans"] as Array).back()
	span["to_tick"] = tick
	span["clip_to"] = _clip_seconds()


## Closes every fast span still open, as the timeline ends.
func _end_pace(pace: Dictionary, tick: int) -> void:
	if int(pace["depth"]) > 0:
		pace["depth"] = 1
		_pace(pace, false, 0, tick)


## Where the movie is, in seconds of the clip: the frames drawn so far over
## the movie's frame rate.
func _clip_seconds() -> float:
	return snappedf(Engine.get_frames_drawn() / float(_filming_fps), 0.01)


## What an until step that held says: its condition, the value it read, how
## long it waited, whether it held as it began, and the moment of the game.
func _held_facts(waiting: Dictionary, since: int, already: bool, now: Callable) -> Dictionary:
	var facts: Dictionary = waiting["until"].held(int(now.call()) - since, already)
	facts["step"] = waiting["step"]
	var time: Object = _agent.handler("time")
	if time != null:
		facts["at"] = time.stamp()
	return facts


## Why the timeline stops now, or "". The creator's press stops it, and so do
## the agent's own pause coming back and the shell holding the game until the
## creator clicks in. The game pausing itself does not, nor does a picture held
## on its frame, which pauses the tree for a frame or two.
func _why_stop(tree: SceneTree) -> String:
	if not _taken_over_by.is_empty():
		return "creator"
	if tree.paused:
		var time: Object = _agent.handler("time")
		if time != null and not time.frame_held() and (time.held_by_agent() or time.shell_holds_cursor()):
			return "paused"
	return ""


## Whether a picture holds the game on its frame: a tick it pauses is no tick
## of the game's.
func _frame_held() -> bool:
	var time: Object = _agent.handler("time")
	return time != null and time.frame_held()


## Why the game is paused, in words an agent acts on: each pause holding it,
## and what can still be done.
static func paused_words(agent: Node) -> String:
	var time: Object = agent.handler("time")
	var by: Array = time.paused_by() if time != null else []
	var why := PackedStringArray()
	if by.has("agent"):
		why.append("you paused it with flockbay_game_time")
	if by.has("game"):
		why.append("the game paused itself (its own code set get_tree().paused); flockbay_game_input still plays into it, reaching the nodes that process while paused such as its pause menu, and flockbay_game_time with paused: false resumes it")
	if by.has("cursor"):
		why.append("the game keeps capturing the mouse, so Play holds it paused until the creator clicks into the Game screen (Click to play shows over it). Your input never counts as that click, since going in puts the game's capture on the creator's own cursor, and resuming it with flockbay_game_time leaves it held. Ask the creator to click into the game, or start a background run with flockbay_run_headless {draw: true} and pass its run to flockbay_game_input, where the game keeps its capture and mouse look turns for your input")
	var then := " Its state can still be read with flockbay_game_get and flockbay_game_tree."
	if not by.has("cursor"):
		then += " flockbay_game_step advances it tick by tick."
	return "The game is paused: %s.%s" % ["; ".join(why), then]


## Whether a timeline in progress holds `action` down: by the action itself,
## by a key, a button or a stick it pressed that the game's input map gives
## that action, or by a steer.
func holds_action(action: StringName) -> bool:
	for running in _running:
		for event: InputEvent in (running["held"] as Dictionary).values():
			if event is InputEventAction:
				if (event as InputEventAction).action == action:
					return true
			elif InputMap.event_is_action(event, action):
				return true
		for steer: Object in running["steers"]:
			if steer.holds(action):
				return true
	return false


## Notes each input the timeline holds that Godot no longer reads as pressed:
## what it is and when on the timeline's clock, once each. A press reaches the
## game as the frame after it begins, so one is looked at from the frame after
## it went in.
func _note_dropped(held: Dictionary, noted: Dictionary, clock: String, at: int) -> void:
	var seen: Dictionary = noted["seen"]
	for key in seen.keys():
		if not held.has(key):
			seen.erase(key)
	var frame := Engine.get_process_frames()
	for key in held:
		if not seen.has(key):
			seen[key] = frame
			continue
		if int(seen[key]) < 0 or int(seen[key]) == frame or _reads_pressed(held[key]):
			continue
		seen[key] = -1
		(noted["dropped"] as Array).append({"input": _input_words(held[key]), clock: at})


## Whether Godot reads what a press event holds as down now.
static func _reads_pressed(event: InputEvent) -> bool:
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.physical_keycode != KEY_NONE:
			return Input.is_physical_key_pressed(key.physical_keycode)
		return Input.is_key_pressed(key.keycode)
	if event is InputEventMouseButton:
		return Input.is_mouse_button_pressed((event as InputEventMouseButton).button_index)
	if event is InputEventAction:
		return Input.is_action_pressed((event as InputEventAction).action)
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		return Input.is_joy_button_pressed(button.device, button.button_index)
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		return not is_zero_approx(Input.get_joy_axis(motion.device, motion.axis))
	return true


## An input a timeline holds, as its step named it.
static func _input_words(event: InputEvent) -> String:
	if event is InputEventKey:
		var key := event as InputEventKey
		return OS.get_keycode_string(key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode)
	if event is InputEventMouseButton:
		var index := (event as InputEventMouseButton).button_index
		var named: Variant = MOUSE_BUTTONS.find_key(index)
		return "the %s mouse button" % named if named != null else "mouse button %d" % index
	if event is InputEventAction:
		return "the action %s" % (event as InputEventAction).action
	if event is InputEventJoypadButton:
		return "joypad button %d" % (event as InputEventJoypadButton).button_index
	if event is InputEventJoypadMotion:
		return "joypad axis %d" % (event as InputEventJoypadMotion).axis
	return event.as_text()


## Sends one of the timeline's events into the game and remembers what it
## holds. A move to a place takes its `relative` (and its `velocity`, when it
## knows the time since the move before) from where the cursor is as it goes
## in, and a press or a look with no place of its own goes where the cursor is
## then, so a path played before it is followed. Every mouse event carries the
## mouse buttons the timeline holds in its `button_mask`, a press its own
## button too and a release not, as the OS sends them: a move while a button
## is down is a drag to Godot's GUI.
func _send(event: InputEvent, held: Dictionary) -> void:
	if event is InputEventMouse:
		var mouse := event as InputEventMouse
		if mouse.has_meta(TO_META):
			var to: Vector2 = mouse.get_meta(TO_META)
			var from := _to_window(_cursor())
			mouse.position = _to_window(to)
			mouse.global_position = mouse.position
			if mouse is InputEventMouseMotion:
				var motion := mouse as InputEventMouseMotion
				motion.relative = mouse.position - from
				_set_screen(motion, &"screen_relative", motion.relative)
				var gap := float(mouse.get_meta(GAP_META, 0.0))
				if gap > 0.0:
					motion.velocity = motion.relative / (gap / 1000.0)
					_set_screen(motion, &"screen_velocity", motion.velocity)
			_mouse = to
			_name_cursor(mouse.position)
		elif mouse.has_meta(AT_CURSOR_META):
			mouse.position = _to_window(_cursor())
			mouse.global_position = mouse.position
			_name_cursor(mouse.position)
		var buttons := _held_buttons(held)
		if mouse is InputEventMouseButton:
			var bit := 1 << ((mouse as InputEventMouseButton).button_index - 1)
			mouse.button_mask = (buttons | bit) if mouse.is_pressed() else (buttons & ~bit)
		else:
			mouse.button_mask = buttons
	Input.parse_input_event(event)
	_track(held, event)


## Names `at`, a pointer event's place in window pixels, as the agent's cursor
## for the exits library (exits.gd): the game window's native handle and the
## client pixel, which the library maps onto the screen when the engine asks
## GetCursorPos. Windows only; a run with no window has no handle and reads
## the mouse from the events themselves.
static func _name_cursor(at: Vector2) -> void:
	if OS.get_name() != "Windows":
		return
	var window := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	if window != 0:
		OS.set_environment(Exits.CURSOR_ENVIRONMENT, "%d %d %d" % [window, roundi(at.x), roundi(at.y)])


## Moves the cursor to `to` in the game's view now, in one marked motion event,
## and lets it reach the game: `gap_ms` since the move before gives its
## velocity.
func _move_cursor(to: Vector2, held: Dictionary, gap_ms: float) -> void:
	var motion := InputEventMouseMotion.new()
	motion.set_meta(TO_META, to)
	motion.set_meta(GAP_META, gap_ms)
	motion.set_meta(MARK, true)
	_send(motion, held)
	Input.flush_buffered_events()


## The mouse buttons the timeline holds down, as a button mask.
static func _held_buttons(held: Dictionary) -> int:
	var mask := 0
	for event: InputEvent in held.values():
		if event is InputEventMouseButton:
			mask |= 1 << ((event as InputEventMouseButton).button_index - 1)
	return mask


## Remembers what a press holds down until its release goes in.
func _track(held: Dictionary, event: InputEvent) -> void:
	var key := _held_key(event)
	if key.is_empty():
		return
	if event.is_pressed():
		held[key] = event
	else:
		held.erase(key)


func _held_key(event: InputEvent) -> String:
	if event is InputEventKey:
		return "key:%d" % (event as InputEventKey).physical_keycode
	if event is InputEventMouseButton:
		return "mouse:%d" % (event as InputEventMouseButton).button_index
	if event is InputEventAction:
		return "action:%s" % (event as InputEventAction).action
	if event is InputEventJoypadButton:
		return "joy:%d" % (event as InputEventJoypadButton).button_index
	if event is InputEventJoypadMotion:
		return "axis:%d" % (event as InputEventJoypadMotion).axis
	return ""


## Sends the release of everything still held, so nothing stays pressed.
func _let_go(held: Dictionary) -> void:
	for key in held:
		var release: InputEvent = (held[key] as InputEvent).duplicate()
		if release is InputEventJoypadMotion:
			(release as InputEventJoypadMotion).axis_value = 0.0
		elif release is InputEventAction:
			(release as InputEventAction).pressed = false
			(release as InputEventAction).strength = 0.0
		else:
			release.set("pressed", false)
		if release is InputEventMouseButton:
			(release as InputEventMouseButton).button_mask = 0
		release.set_meta(MARK, true)
		Input.parse_input_event(release)
	# Let go now, not as the next frame begins.
	if not held.is_empty():
		Input.flush_buffered_events()
	held.clear()


## A node that sees every event before the game does, to notice the creator.
func _start_watching() -> void:
	_taken_over_by = ""
	if _watch != null:
		return
	var watch := CreatorHands.new()
	watch.process_mode = Node.PROCESS_MODE_ALWAYS
	watch.pressed.connect(func(what: String) -> void:
		if _taken_over_by.is_empty():
			_taken_over_by = what)
	_agent.add_child(watch)
	_watch = watch


func _stop_watching() -> void:
	if _watch != null:
		_watch.queue_free()
		_watch = null


## Whether the timeline is timed in physics ticks, or the words for one that
## names both clocks.
func _timed_on_ticks(params: Dictionary, steps: Array) -> Variant:
	var named_ms := params.has(MS_FIELDS[3])
	var named_ticks := params.has(TICK_FIELDS[3])
	for step in steps:
		if not (step is Dictionary):
			continue
		for index in 3:
			named_ms = named_ms or (step as Dictionary).has(MS_FIELDS[index])
			named_ticks = named_ticks or (step as Dictionary).has(TICK_FIELDS[index])
		var look: Variant = (step as Dictionary).get("look")
		if look is Dictionary:
			named_ms = named_ms or (look as Dictionary).has(LOOK_OVER[0])
			named_ticks = named_ticks or (look as Dictionary).has(LOOK_OVER[1])
	if named_ms and named_ticks:
		return "A timeline is timed in milliseconds (%s) or in physics ticks (%s), not both." % [", ".join(MS_FIELDS), ", ".join(TICK_FIELDS)]
	return named_ticks


## The clock a timeline is timed on: the names of its fields, its defaults
## and how many of its units make a second. A tick's defaults are the
## millisecond ones at this game's physics rate.
func _clock(on_ticks: bool) -> Dictionary:
	if not on_ticks:
		return {
			"at": MS_FIELDS[0], "hold": MS_FIELDS[1], "wait": MS_FIELDS[2], "wait_after": MS_FIELDS[3],
			"hold_default": DEFAULT_HOLD_MS, "gap": CHARACTER_GAP_MS,
			"wait_after_default": DEFAULT_WAIT_AFTER_MS, "per_second": 1000,
			"over": LOOK_OVER[0], "look_gap": LOOK_EVENT_MS,
		}
	var rate := maxi(1, Engine.physics_ticks_per_second)
	return {
		"at": TICK_FIELDS[0], "hold": TICK_FIELDS[1], "wait": TICK_FIELDS[2], "wait_after": TICK_FIELDS[3],
		"hold_default": maxi(1, roundi(DEFAULT_HOLD_MS * rate / 1000.0)), "gap": 1,
		"wait_after_default": maxi(1, roundi(DEFAULT_WAIT_AFTER_MS * rate / 1000.0)), "per_second": rate,
		"over": LOOK_OVER[1], "look_gap": 1,
	}


## The events one step makes, each with its time on the timeline's clock, and
## when the step ends; or the words for what is wrong with it.
func _events_for(step: Dictionary, start: int, clock: Dictionary) -> Variant:
	var hold := maxi(0, int(step.get(clock["hold"], clock["hold_default"])))
	var gap: int = clock["gap"]
	if step.has("move_to"):
		var target: Variant = _position(step["move_to"])
		if target is String:
			return target
		return {"events": [[start, _motion(target)]], "end": start}
	if step.has("look"):
		return _look(step["look"], start, clock)
	if step.has("text"):
		var events := []
		var time := start
		for character in str(step["text"]):
			var press := InputEventKey.new()
			press.unicode = character.unicode_at(0)
			var code := OS.find_keycode_from_string(character.to_upper())
			press.keycode = code
			press.physical_keycode = code
			press.pressed = true
			var release: InputEventKey = press.duplicate()
			release.pressed = false
			events.append([time, press])
			events.append([time + gap, release])
			time += gap * 2
		return {"events": events, "end": time}
	if step.has("action"):
		var action := str(step["action"])
		if not InputMap.has_action(action):
			var names := PackedStringArray()
			for existing in InputMap.get_actions():
				if not str(existing).begins_with("ui_"):
					names.append(str(existing))
			return "The game has no input action '%s'. Its actions: %s (and Godot's ui_* actions)." % [action, ", ".join(names) if not names.is_empty() else "none"]
		var press := InputEventAction.new()
		press.action = action
		press.pressed = true
		press.strength = clampf(float(step.get("strength", 1.0)), 0.0, 1.0)
		var release: InputEventAction = press.duplicate()
		release.pressed = false
		release.strength = 0.0
		return {"events": [[start, press], [start + hold, release]], "end": start + hold}
	if step.has("key"):
		var parsed: Variant = parse_input(str(step["key"]))
		if parsed is String:
			return parsed
		var press: InputEvent = parsed
		var events := []
		if press is InputEventKey:
			var key := press as InputEventKey
			key.keycode = key.physical_keycode
			key.key_label = key.physical_keycode
			key.pressed = true
		elif press is InputEventMouseButton:
			# With a position it moves there first; without one it presses where
			# the cursor is when it goes in.
			if step.has("position"):
				var at: Variant = _position(step["position"])
				if at is String:
					return at
				events.append([start, _motion(at)])
			var button := press as InputEventMouseButton
			button.set_meta(AT_CURSOR_META, true)
			button.pressed = true
		elif press is InputEventJoypadButton:
			(press as InputEventJoypadButton).pressed = true
		elif press is InputEventJoypadMotion:
			var motion := press as InputEventJoypadMotion
			if step.has("value"):
				var value: Variant = step["value"]
				if not (value is float or value is int):
					return "A joypad axis value is a number from -1 to 1, such as 0.5 for half tilt."
				motion.axis_value = clampf(float(value), -1.0, 1.0)
			elif motion.axis_value == 0.0:
				return "'%s': give the axis a direction, such as Joypad Axis 0- (left stick left), or a value from -1 to 1." % step["key"]
		var release: InputEvent = press.duplicate()
		if release is InputEventJoypadMotion:
			(release as InputEventJoypadMotion).axis_value = 0.0
		else:
			release.set("pressed", false)
		if release is InputEventMouseButton:
			release.set_meta(AT_CURSOR_META, true)
		events.append([start, press])
		events.append([start + hold, release])
		return {"events": events, "end": start + hold}
	if step.has(clock["wait"]):
		return {"events": [], "end": start + maxi(0, int(step[clock["wait"]]))}
	return "Give each step one of key, action, text, move_to, look, click, drag, %s, until, walk_to or drive_to." % clock["wait"]


## A look step's events: the mouse moved by dx, dy (the game's view pixels)
## where it is, spread one event a frame or a tick over the step's length, each
## with its share in relative and screen_relative (window pixels, as real
## input arrives) and the speed in velocity.
func _look(look: Variant, start: int, clock: Dictionary) -> Variant:
	var shape: String = "look is {\"dx\": 200, \"dy\": 0, \"%s\": 250}: how far the mouse moves in the game's view pixels, and over how long." % clock["over"]
	if not look is Dictionary:
		return shape
	var asked := look as Dictionary
	var other: String = LOOK_OVER[1] if clock["over"] == LOOK_OVER[0] else LOOK_OVER[0]
	if asked.has(other):
		return "This timeline is timed in %s, so its look takes %s, not %s." % ["ticks" if clock["over"] == LOOK_OVER[1] else "milliseconds", clock["over"], other]
	for name in ["dx", "dy"]:
		if asked.has(name) and not (asked[name] is float or asked[name] is int):
			return shape
	var over := maxi(0, int(asked.get(clock["over"], 0)))
	var gap: int = clock["look_gap"]
	var count := maxi(1, over / gap)
	var share := _agent.get_viewport().get_final_transform().basis_xform(
		Vector2(float(asked.get("dx", 0.0)), float(asked.get("dy", 0.0))) / count)
	var seconds := float(gap) / float(clock["per_second"])
	var events := []
	for i in count:
		var motion := InputEventMouseMotion.new()
		motion.set_meta(AT_CURSOR_META, true)
		motion.relative = share
		_set_screen(motion, &"screen_relative", share)
		motion.velocity = share / seconds
		_set_screen(motion, &"screen_velocity", motion.velocity)
		events.append([start + i * gap, motion])
	return {"events": events, "end": start + over}


## Reads "Space", "Ctrl+S", "Mouse Left", "Mouse Wheel Up", "Joypad Button 0"
## or "Joypad Axis 1+" into an InputEvent, or the words for why it cannot.
static func parse_input(text: String) -> Variant:
	var source := text.strip_edges()
	var lower := source.to_lower()
	if lower.begins_with("mouse "):
		var which := lower.trim_prefix("mouse ").strip_edges()
		if not MOUSE_BUTTONS.has(which):
			return "Unknown mouse button '%s'. Use Mouse Left, Mouse Right, Mouse Middle, Mouse Wheel Up or Mouse Wheel Down." % source
		var mouse := InputEventMouseButton.new()
		mouse.button_index = MOUSE_BUTTONS[which]
		return mouse
	if lower.begins_with("joypad button "):
		var index := lower.trim_prefix("joypad button ").strip_edges()
		if not index.is_valid_int():
			return "'%s': use Joypad Button followed by a number, such as Joypad Button 0 (the bottom face button)." % source
		var button := InputEventJoypadButton.new()
		button.button_index = index.to_int()
		button.device = -1
		return button
	if lower.begins_with("joypad axis "):
		var spec := lower.trim_prefix("joypad axis ").strip_edges()
		# No sign is an axis whose step gives its value.
		var direction := 1.0 if spec.ends_with("+") else -1.0 if spec.ends_with("-") else 0.0
		var axis := spec.trim_suffix("+").trim_suffix("-").strip_edges()
		if not axis.is_valid_int():
			return "'%s': use Joypad Axis, a number and + or -, such as Joypad Axis 0- (left stick left), or a number with a value from -1 to 1." % source
		var motion := InputEventJoypadMotion.new()
		motion.axis = axis.to_int()
		motion.axis_value = direction
		motion.device = -1
		return motion
	var parts := source.split("+")
	var key_name := parts[-1].strip_edges()
	if key_name == "" and source.ends_with("+"):
		key_name = "Plus"
	var keycode := OS.find_keycode_from_string(key_name)
	if keycode == KEY_NONE:
		return "Unknown key '%s'. Use names such as A, Space, Enter, Escape, Left, Shift, F1, or Ctrl+S." % source
	var key_event := InputEventKey.new()
	key_event.physical_keycode = keycode
	for i in parts.size() - 1:
		match parts[i].strip_edges().to_lower():
			"ctrl", "control":
				key_event.ctrl_pressed = true
			"shift":
				key_event.shift_pressed = true
			"alt", "option":
				key_event.alt_pressed = true
			"meta", "cmd", "command", "super", "win":
				key_event.meta_pressed = true
			_:
				return "Unknown modifier '%s' in '%s'. Use Ctrl, Shift, Alt or Meta." % [parts[i], source]
	return key_event


## Where the timeline's cursor is in the game's view: where its last move
## went, the middle of the view before any.
func _cursor() -> Vector2:
	if _mouse.x < 0:
		var size := _agent.get_viewport().get_visible_rect().size
		_mouse = size / 2.0
	return _mouse


func _position(value: Variant) -> Variant:
	if value is Array and (value as Array).size() == 2 and (value[0] is float or value[0] is int) and (value[1] is float or value[1] is int):
		return Vector2(value[0], value[1])
	return "A position is [x, y] in the game's view, such as [640, 360]."


## A move to `target` in the game's view, whose place and `relative` are
## taken as it goes in (`_send`).
func _motion(target: Vector2) -> InputEventMouseMotion:
	var motion := InputEventMouseMotion.new()
	motion.set_meta(TO_META, target)
	return motion


## From the game's view to window pixels, where the engine expects mouse input.
func _to_window(position: Vector2) -> Vector2:
	return _agent.get_viewport().get_final_transform() * position


## Sees every input event before the game does and names the creator's own
## presses: a key, mouse button or joypad button without the timeline's mark.
## Moves are not presses: a hand resting on the mouse takes nothing over.
## Says when a physics tick's nodes are done: it processes after every other
## node, paused or not, and `ended` is that moment.
class TickEnd:
	extends Node

	signal ended

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_physics_priority = 0x7fffffff

	func _physics_process(_delta: float) -> void:
		ended.emit()


class CreatorHands:
	extends Node

	signal pressed(what: String)

	func _input(event: InputEvent) -> void:
		if event.has_meta(MARK) or not event.is_pressed() or event.is_echo():
			return
		if event is InputEventKey:
			pressed.emit(OS.get_keycode_string((event as InputEventKey).get_physical_keycode_with_modifiers()))
		elif event is InputEventMouseButton:
			pressed.emit("the mouse")
		elif event is InputEventJoypadButton:
			pressed.emit("a gamepad button")


## A motion's screen_relative or screen_velocity, which Godot 4.3 added; an
## older Godot has only relative and velocity.
static func _set_screen(motion: InputEventMouseMotion, property: StringName, value: Vector2) -> void:
	if property in motion:
		motion.set(property, value)
