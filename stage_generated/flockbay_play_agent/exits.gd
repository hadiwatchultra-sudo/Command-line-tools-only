extends RefCounted

## Every handoff out of the game (a web page, an email, a file opened with the
## system's program, the Steam overlay's web or store page) that a run an
## agent plays makes, captured and never opened.
##
## A button that leaves the game reads as done whether or not anything opened:
## OS.shell_open answers OK once the system takes the address, and GodotSteam's
## overlay calls answer nothing. So the one way to know such a button works is
## to see the call it made and the address it named.
##
## The app hands every Play, background run and headless run on Windows the
## exits library (FLOCKBAY_EXITS_LIBRARY, a GDExtension descriptor in the
## app's own data folder), and this loads it as it is made. The library takes
## the engine's ShellExecuteW, which OS.shell_open and
## OS.shell_show_in_file_manager go through, and, where GodotSteam is loaded,
## its activateGameOverlayToWebPage and activateGameOverlayToStore. While
## capture is on, each such call is written down and not made, and the game is
## told it worked, as a real open tells it. While capture is off, each goes to
## the real call, untouched.
##
## Capture is on for the whole of a run nobody is playing: a background run
## (FLOCKBAY_RUN_ID) and a run with no link to the app (a headless run). In
## Play it is on while an agent's input plays and for AFTER_INPUT_MSEC after
## (`agent_input`), so the creator's own press opens their page as it always
## did.
##
## The library also takes the engine's GetCursorPos, which every read of the
## mouse's place goes through on Windows (Viewport.get_mouse_position, so
## get_global_mouse_position and get_local_mouse_position, a drop's position,
## the motion Godot makes to refresh hover after the scene changes). An agent's
## input is events and moves no OS cursor, so without it game code that polls
## the mouse reads the creator's own mouse in Play and nothing meaningful in a
## background run. The input handler names the agent's cursor as it sends each
## pointer event (FLOCKBAY_AGENT_CURSOR: the window's native handle and the
## client pixel the event went in at), and while capture is on the library
## answers that point on the screen. This unsets it as capture goes off, so the
## agent's cursor holds from an input's first pointer event: to the end of a
## run nobody is playing, and in Play until AFTER_INPUT_MSEC after the input,
## when the creator's mouse is theirs again.
##
## Each capture names the control it came from: the one under the mouse when
## the last press was a mouse button or a touch, else the focused one, as
## Godot has them when the capture is read. Captures are read at the start of
## every physics tick and every frame, so that is the tick or frame the call
## was made on, or the next.
##
##   list {since_msec?}
##       {captured, capturing}, with `note` when this run cannot capture and
##       `dropped` once more than MOST_KEPT were captured.
##
## Each capture: {address, scheme, at_msec (Time.get_ticks_msec), control
## ({path, class, text, by} or null), opened: false, via}, with `verb` and
## `parameters` when the call named them and `cut` when the address was too
## long to keep whole. `by` is hover or focus.
##
## The library and this share the process environment and nothing else: the
## switch FLOCKBAY_EXITS_CAPTURE, and each capture in FLOCKBAY_EXIT_<n> with
## FLOCKBAY_EXITS_COUNT the last n, written in that order under one lock, so a
## count read names only entries already there. Each entry is read once, in
## order, and unset, so none is lost or read twice.
##
## A run on macOS or Linux has no library: nothing is captured there (`list`'s
## note says so), and game code that polls the mouse reads the OS cursor.

const TOPIC := "exits"
const Codec := preload("codec.gd")
const LIBRARY_ENVIRONMENT := "FLOCKBAY_EXITS_LIBRARY"
const CAPTURE_ENVIRONMENT := "FLOCKBAY_EXITS_CAPTURE"
const COUNT_ENVIRONMENT := "FLOCKBAY_EXITS_COUNT"
const ENTRY_ENVIRONMENT := "FLOCKBAY_EXIT_%d"
const TAKEN_ENVIRONMENT := "FLOCKBAY_EXITS_TAKEN"
## The agent's cursor, "<window> <x> <y>", which the input handler names.
const CURSOR_ENVIRONMENT := "FLOCKBAY_AGENT_CURSOR"
const RUN_ID_ENVIRONMENT := "FLOCKBAY_RUN_ID"
const PORT_ENVIRONMENT := "FLOCKBAY_PLAY_LINK_PORT"
## How long capture stays on in Play after an agent's input ends.
const AFTER_INPUT_MSEC := 3000
## The most of a control's text a capture keeps.
const TEXT_MOST := 60
## The most captures kept; past it the oldest go first.
const MOST_KEPT := 1000

var _agent: Node
## Capture is on for the whole run.
var _always := false
## Why this run cannot capture, or "" when it can.
var _note := ""
var _loaded := false
## The last entry read.
var _read := 0
var _captured: Array[Dictionary] = []
var _dropped := 0
## When the last read began (Time.get_ticks_msec): a capture read later was
## made after it.
var _read_at_msec := 0
## Agent input timelines playing now, and when capture ends after the last.
var _inputs_playing := 0
var _until_msec := 0
var _capturing := false
var _press_by_mouse := true


func _init(agent: Node) -> void:
	_agent = agent
	_always = OS.get_environment(RUN_ID_ENVIRONMENT).strip_edges().is_valid_int() \
		or OS.get_environment(PORT_ENVIRONMENT).strip_edges().is_empty()
	_forget_inherited()
	_note = _load()
	if not _loaded:
		return
	_read_at_msec = Time.get_ticks_msec()
	_switch()
	var tree := agent.get_tree()
	tree.physics_frame.connect(_step)
	tree.process_frame.connect(_step)
	var watch := LastPress.new()
	watch.pressed.connect(func(by_mouse: bool) -> void: _press_by_mouse = by_mouse)
	agent.add_child.call_deferred(watch)


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"list":
			var answer := {
				"captured": captured_since(int(params.get("since_msec", 0))),
				"capturing": _capturing,
			}
			if not _note.is_empty():
				answer["note"] = _note
			if _dropped > 0:
				answer["dropped"] = _dropped
			return answer
	return _agent.failure("unknown_method", "The running game's exits answer list, not '%s'." % verb)


## True while an agent's timeline plays; capture stays on until 3 s after the
## last false. Each true is paired with one false, so timelines that overlap
## keep it on until the last of them ends.
func agent_input(active: bool) -> void:
	_drain()
	if active:
		_inputs_playing += 1
	elif _inputs_playing > 0:
		_inputs_playing -= 1
		if _inputs_playing == 0:
			_until_msec = Time.get_ticks_msec() + AFTER_INPUT_MSEC
	_switch()


## Every exit captured at or after `since_msec` (Time.get_ticks_msec()), oldest first:
## {"address": String, "scheme": String, "at_msec": int,
##  "control": {"path": String, "class": String, "text": String} or null, "opened": false}
func captured_since(since_msec: int) -> Array:
	_drain()
	var found := []
	for capture in _captured:
		if int(capture["at_msec"]) >= since_msec:
			found.append(capture.duplicate(true))
	return found


## Why this run cannot capture its exits, or "" when it can.
func note() -> String:
	return _note


## A run another run started inherits that run's environment: entries left in
## it are the other run's, and its switch is not this run's.
func _forget_inherited() -> void:
	var inherited := OS.get_environment(COUNT_ENVIRONMENT).to_int()
	for index in range(1, inherited + 1):
		OS.unset_environment(ENTRY_ENVIRONMENT % index)
	OS.unset_environment(COUNT_ENVIRONMENT)
	OS.unset_environment(TAKEN_ENVIRONMENT)
	OS.unset_environment(CURSOR_ENVIRONMENT)
	OS.set_environment(CAPTURE_ENVIRONMENT, "0")


## Loads the library the app named, and answers why exits are not captured in
## this run, or "" once the engine's ShellExecuteW is taken.
func _load() -> String:
	var descriptor := OS.get_environment(LIBRARY_ENVIRONMENT).strip_edges()
	if descriptor.is_empty():
		if OS.get_name() == "Windows":
			return "The app did not hand this run its exits library, so exits are not captured: OS.shell_open opens for real in this run."
		return "Exits are not captured on %s: OS.shell_open and the Steam overlay open for real in this run." % OS.get_name()
	var status := GDExtensionManager.load_extension(descriptor)
	if status != GDExtensionManager.LOAD_STATUS_OK and status != GDExtensionManager.LOAD_STATUS_ALREADY_LOADED:
		return "The exits library at %s did not load, so exits are not captured: OS.shell_open opens for real in this run." % descriptor
	var taken := OS.get_environment(TAKEN_ENVIRONMENT).split(" ", false)
	if taken.size() != 3 or taken[0].to_int() == 0:
		return "The exits library found no ShellExecuteW in this engine to take, so exits are not captured: OS.shell_open opens for real in this run."
	_loaded = true
	return ""


func _step() -> void:
	_drain()
	_switch()


## Turns capture on or off for the library, which reads the switch on every call.
## Off forgets the agent's cursor, so the next input's hold starts at its own
## first pointer event.
func _switch() -> void:
	if not _loaded:
		return
	var on := _always or _inputs_playing > 0 or Time.get_ticks_msec() < _until_msec
	if on != _capturing:
		_capturing = on
		OS.set_environment(CAPTURE_ENVIRONMENT, "1" if on else "0")
		if not on:
			OS.unset_environment(CURSOR_ENVIRONMENT)


## Takes every capture the library wrote since the last read, each named with
## the control Godot has now.
func _drain() -> void:
	if not _loaded:
		return
	var began := _read_at_msec
	_read_at_msec = Time.get_ticks_msec()
	var count := OS.get_environment(COUNT_ENVIRONMENT).to_int()
	if count <= _read:
		return
	var control: Variant = _control_now()
	var now_unix_msec := Time.get_unix_time_from_system() * 1000.0
	while _read < count:
		_read += 1
		var name := ENTRY_ENVIRONMENT % _read
		var text := OS.get_environment(name)
		OS.unset_environment(name)
		var entry: Variant = JSON.parse_string(text) if not text.is_empty() else null
		if not (entry is Dictionary):
			continue
		# Made after the last read began and before this one: the wall clock
		# places it between the two.
		var age := roundi(now_unix_msec - float(entry.get("unix_ms", now_unix_msec)))
		_keep(_capture(entry, control, clampi(_read_at_msec - age, began, _read_at_msec)))


func _capture(entry: Dictionary, control: Variant, at_msec: int) -> Dictionary:
	var address := str(entry.get("address", ""))
	var verb := str(entry.get("verb", ""))
	var parameters := str(entry.get("parameters", ""))
	var capture := {
		"address": address,
		"scheme": scheme_of(address),
		"at_msec": at_msec,
		"control": (control as Dictionary).duplicate() if control is Dictionary else null,
		"opened": false,
		"via": _via(str(entry.get("via", "")), address, parameters),
	}
	if not verb.is_empty():
		capture["verb"] = verb
	if not parameters.is_empty():
		capture["parameters"] = parameters
	if entry.get("cut", false):
		capture["cut"] = true
	return capture


func _keep(capture: Dictionary) -> void:
	_captured.append(capture)
	if _captured.size() > MOST_KEPT:
		_captured.pop_front()
		_dropped += 1


## The call the game made, as the game names it.
static func _via(taken: String, address: String, parameters: String) -> String:
	match taken:
		"ShellExecuteW":
			# OS.shell_show_in_file_manager hands Explorer the path to show.
			if address.get_file().to_lower() == "explorer.exe" and not parameters.is_empty():
				return "OS.shell_show_in_file_manager"
			return "OS.shell_open"
		"ActivateGameOverlayToWebPage":
			return "Steam.activateGameOverlayToWebPage"
		"ActivateGameOverlayToStore":
			return "Steam.activateGameOverlayToStore"
	return taken


## The address's URL scheme in lower case (https, mailto, steam), or "file"
## for a path, which names none: a drive letter is not a scheme.
static func scheme_of(address: String) -> String:
	if address.is_empty():
		return ""
	var colon := address.find(":")
	if colon > 1:
		var scheme := RegEx.create_from_string("^[A-Za-z][A-Za-z0-9+.\\-]*$")
		if scheme.search(address.left(colon)) != null:
			return address.left(colon).to_lower()
	return "file"


## The control the last press went to: under the mouse after a click, else
## focused, else whichever of the two there is. Null when there is neither.
func _control_now() -> Variant:
	var viewport := _agent.get_viewport()
	var hovered := _hovered_in(viewport)
	var focused := _focused_in(viewport)
	var control: Control = hovered if _press_by_mouse else focused
	var by := "hover" if _press_by_mouse else "focus"
	if control == null:
		control = focused if _press_by_mouse else hovered
		by = "focus" if _press_by_mouse else "hover"
	if control == null:
		return null
	# Named as the UI listing and a click's answer name a control.
	return {"path": str(control.get_path()), "class": Codec.type_name(control), "text": _shown_text(control), "by": by}


## The control under the mouse in `viewport`: in the embedded window on top
## that has one, and through a SubViewportContainer into what it shows.
static func _hovered_in(viewport: Viewport) -> Control:
	var windows := viewport.get_embedded_subwindows()
	for index in range(windows.size() - 1, -1, -1):
		var window: Window = windows[index]
		if window.visible:
			var inside := _hovered_in(window)
			if inside != null:
				return inside
	return _through(Codec.hovered_control(viewport), true)


## The focused control in `viewport`: in the focused embedded window on top,
## and through a SubViewportContainer into what it shows.
static func _focused_in(viewport: Viewport) -> Control:
	var windows := viewport.get_embedded_subwindows()
	for index in range(windows.size() - 1, -1, -1):
		var window: Window = windows[index]
		if window.visible and window.has_focus():
			var inside := _focused_in(window)
			if inside != null:
				return inside
	return _through(viewport.gui_get_focus_owner(), false)


static func _through(control: Control, hovered: bool) -> Control:
	if control is SubViewportContainer:
		for child in control.get_children():
			if child is SubViewport:
				var shown := child as SubViewport
				var inside := _hovered_in(shown) if hovered else _focused_in(shown)
				if inside != null:
					return inside
	return control


## The text `control` shows, else the first text a visible control inside it
## shows, else its tooltip: on one line, cut to TEXT_MOST characters.
func _shown_text(control: Control) -> String:
	var text := _own_text(control)
	if text.is_empty():
		for inside in control.find_children("*", "Control", true, false):
			if (inside as Control).is_visible_in_tree():
				text = _own_text(inside as Control)
				if not text.is_empty():
					break
	if text.is_empty():
		text = control.tooltip_text
	text = " ".join(text.replace("\n", " ").replace("\t", " ").split(" ", false))
	return text.left(TEXT_MOST)


## A control's own text, read as the UI listing reads it when the tree handler
## is staged.
func _own_text(control: Control) -> String:
	var reader: Object = _agent.handler("tree")
	if reader != null and reader.has_method("ui_text"):
		return str(reader.ui_text(control))
	if control is RichTextLabel:
		return (control as RichTextLabel).get_parsed_text().strip_edges()
	var text: Variant = control.get("text")
	return str(text).strip_edges() if text is String else ""


## Says whether each press is the mouse's or a touch, so a capture names the
## control under the mouse after a click and the focused one after a key, a
## gamepad button or an action.
class LastPress:
	extends Node

	signal pressed(by_mouse: bool)

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _input(event: InputEvent) -> void:
		if event.is_echo():
			return
		if event is InputEventMouseButton or event is InputEventScreenTouch:
			pressed.emit(true)
		elif event is InputEventKey or event is InputEventJoypadButton or event is InputEventAction:
			pressed.emit(false)
