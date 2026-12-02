@tool
extends VBoxContainer
## The Game screen's Output: what the game printed in its last run and the
## errors it reported, in every view, Minimal included, where Godot's bottom
## panel (Output and the Debugger) is put away.
##
## It hears the game the way Godot's own Output and Debugger do: the app's Play
## attaches every run to this editor's debug server (agent/debug.gd), and each
## session's tab in the Debugger (`ScriptEditorDebugger`) says the game's
## prints as `output` (the line and its EditorLog::MessageType) and its errors
## and warnings as `debug_data` "error" (DebuggerMarshalls::OutputError: the
## time, the source file, function and line, the message and its stack). A Play
## that failed before the game attached says what Godot printed on the way
## through the app instead (`add_failed_start`).
##
## A strip at the foot of the Game screen carries Output, the run's error count,
## Open in Debugger where the view shows the Debugger, and Clear Output. The
## lines show in Output's own font, errors and warnings in the editor's error
## and warning colours, and every `res://path:line` is a link that opens the
## script at that line (`open_path`). The lines clear when a Play starts, as
## Godot's Output does with Always Clear Output on Play (its default), and the
## drawer opens by itself after a run that reported an error.
##
## The signal, class and setting names reached for are Godot 4.7.2's.

## A `res://path:line` in a line was pressed. `line` is 0 when it names none.
signal open_path(path: String, line: int)
## The drawer's height changed: the game's area above it changes with it.
signal height_changed

const FB_TEXT := preload("text.gd")

## A session's tab in the Debugger.
const SESSION_CLASS := "ScriptEditorDebugger"
## The Debugger, a dock of the bottom panel in 4.7.
const DEBUGGER_CLASS := "EditorDebuggerNode"
## EditorLog::MessageType, as `output` carries it.
const MSG_TYPE_ERROR := 1
const MSG_TYPE_STD_RICH := 2
const MSG_TYPE_WARNING := 3
## Godot's Run > Output > Always Clear Output on Play.
const CLEAR_ON_PLAY_SETTING := "run/output/always_clear_output_on_play"
## The most lines kept: the oldest go first, as in Godot's Output.
const MOST_LINES := 2000
## The stack frames shown under an error, the top one first.
const STACK_FRAMES_MOST := 8
## The body's height, before the editor's scale, and its share of the Game
## screen at most.
const BODY_HEIGHT := 220.0
const BODY_MOST_SHARE := 0.5
## A path in the project, with its line when there is one.
const PROJECT_PATH_PATTERN := "res://[^\\s:()\\[\\]\"',]+(?::\\d+)?"

var _toggle: Button = null
var _count: Label = null
var _debugger_button: Button = null
var _clear_button: Button = null
var _body: PanelContainer = null
var _log: RichTextLabel = null
var _empty: Label = null
var _path_pattern := RegEx.new()
var _lines := 0
## Errors (not warnings) since the lines were last cleared.
var _errors := 0
## Errors the run under way has reported.
var _run_errors := 0
## The sessions this drawer hears, by instance id.
var _heard := {}
var _debugger_shown := false


func _init() -> void:
	name = "FlockbayOutput"
	_path_pattern.compile(PROJECT_PATH_PATTERN)
	add_theme_constant_override("separation", 0)
	var scale := EditorInterface.get_editor_scale()
	var strip := HBoxContainer.new()
	strip.name = "OutputStrip"
	strip.add_theme_constant_override("separation", roundi(4 * scale))
	add_child(strip)
	_toggle = Button.new()
	_toggle.flat = true
	_toggle.toggle_mode = true
	_toggle.text = FB_TEXT.OUTPUT
	_toggle.tooltip_text = FB_TEXT.OUTPUT_TOOLTIP
	_toggle.focus_mode = Control.FOCUS_NONE
	_toggle.toggled.connect(_on_toggled)
	strip.add_child(_toggle)
	_count = Label.new()
	_count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_count.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_count.mouse_filter = Control.MOUSE_FILTER_PASS
	strip.add_child(_count)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.add_child(gap)
	_debugger_button = Button.new()
	_debugger_button.flat = true
	_debugger_button.text = FB_TEXT.OPEN_IN_DEBUGGER
	_debugger_button.tooltip_text = FB_TEXT.OPEN_IN_DEBUGGER_TOOLTIP
	_debugger_button.focus_mode = Control.FOCUS_NONE
	_debugger_button.visible = false
	_debugger_button.pressed.connect(_open_debugger)
	strip.add_child(_debugger_button)
	_clear_button = Button.new()
	_clear_button.flat = true
	_clear_button.tooltip_text = FB_TEXT.CLEAR_OUTPUT
	_clear_button.focus_mode = Control.FOCUS_NONE
	_clear_button.pressed.connect(clear)
	strip.add_child(_clear_button)
	_body = PanelContainer.new()
	_body.name = "OutputBody"
	_body.visible = false
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_body)
	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.selection_enabled = true
	_log.context_menu_enabled = true
	_log.focus_mode = Control.FOCUS_CLICK
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log.meta_underlined = true
	_log.meta_clicked.connect(_on_meta_clicked)
	_body.add_child(_log)
	_empty = Label.new()
	_empty.text = FB_TEXT.OUTPUT_EMPTY
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(_empty)
	theme_changed.connect(_wear_the_editor_theme)
	_wear_the_editor_theme()
	_show_count()


## How tall the drawer stands at the foot of a Game screen `screen_height`
## tall: the strip, and the body while it is open.
func height_in(screen_height: float) -> float:
	var strip := (get_child(0) as Control).get_combined_minimum_size().y
	if not _toggle.button_pressed:
		return strip
	var body := minf(BODY_HEIGHT * EditorInterface.get_editor_scale(), screen_height * BODY_MOST_SHARE)
	return strip + maxf(body, 0.0)


func is_open() -> bool:
	return _toggle.button_pressed


func set_open(open: bool) -> void:
	if _toggle.button_pressed != open:
		_toggle.button_pressed = open


## Whether the view shows the Debugger, which has each error's stack and
## locals: Open in Debugger shows only then.
func set_debugger_shown(shown: bool) -> void:
	_debugger_shown = shown
	_debugger_button.visible = shown and _errors > 0


## A Play is starting: the last run's lines clear, as Godot's Output clears on
## Play by default, and every session the Debugger has now is heard.
func begin_run() -> void:
	_run_errors = 0
	if bool(EditorInterface.get_editor_settings().get_setting(CLEAR_ON_PLAY_SETTING)):
		clear()
	hear_sessions()


## The run ended: the drawer opens when it reported an error.
func end_run() -> void:
	if _run_errors > 0:
		set_open(true)
	_run_errors = 0


## Hears every session's tab in the Debugger not heard yet: the Debugger adds
## one for each game attached at once, up to four.
func hear_sessions() -> void:
	for node in EditorInterface.get_base_control().find_children("*", SESSION_CLASS, true, false):
		var id := node.get_instance_id()
		if _heard.has(id) or not node.has_signal("output") or not node.has_signal("debug_data"):
			continue
		_heard[id] = true
		node.connect("output", _on_output)
		node.connect("debug_data", _on_debug_data)


## A Play that failed before the game attached: the reason, then what Godot
## printed on the way, its errors in red. The drawer opens on an error.
func add_failed_start(reason: String, output: Variant) -> void:
	if not (output is Array) or (output as Array).is_empty():
		return
	_add_line(_escaped(reason), &"bold")
	var errored := false
	for line: Variant in output:
		var text := str(line)
		if is_error_line(text):
			errored = true
			_add_line(_linked(_escaped(text)), &"error")
		else:
			_add_line(_linked(_escaped(text)))
	if errored:
		_count_error()
		set_open(true)


## A line from the editor itself, in bold, and the drawer open on it.
func add_note(text: String) -> void:
	_add_line(_escaped(text), &"bold")
	set_open(true)


## Whether a line Godot printed is one of its error lines.
static func is_error_line(text: String) -> bool:
	var bare := text.strip_edges()
	for start in ["ERROR", "SCRIPT ERROR", "USER ERROR", "USER SCRIPT ERROR", "Parse Error", "FATAL"]:
		if bare.begins_with(start):
			return true
	return false


func clear() -> void:
	_log.clear()
	_lines = 0
	_errors = 0
	_show_count()


func _on_toggled(_open: bool) -> void:
	_body.visible = _toggle.button_pressed
	_show_fold()
	height_changed.emit()


## The toggle's arrow, as Godot's foldable sections show theirs.
func _show_fold() -> void:
	var theme := EditorInterface.get_editor_theme()
	_toggle.icon = theme.get_icon(&"GuiTreeArrowDown" if _toggle.button_pressed else &"GuiTreeArrowRight", &"EditorIcons")


func _on_output(message: String, level: int) -> void:
	match level:
		MSG_TYPE_STD_RICH:
			_add_line(message)
		MSG_TYPE_ERROR:
			_add_line(_linked(_escaped(message)), &"error")
		MSG_TYPE_WARNING:
			_add_line(_linked(_escaped(message)), &"warning")
		_:
			_add_line(_linked(_escaped(message)))


func _on_debug_data(message: String, data: Array) -> void:
	if message != "error":
		return
	var error := error_of(data)
	if error.is_empty():
		return
	var warning: bool = error["warning"]
	var tone := &"warning" if warning else &"error"
	_add_line(_escaped("%s: %s" % ["WARNING" if warning else "ERROR", error["message"]]), tone)
	var source: String = error["file"]
	var stack: Array = error["stack"]
	if source.begins_with("res://"):
		_add_line("   at: %s" % _linked(_escaped(_frame_text(error["function"], source, error["line"]))))
	elif not stack.is_empty():
		var top: Dictionary = stack[0]
		_add_line("   at: %s" % _linked(_escaped(_frame_text(top["function"], top["file"], top["line"]))))
	# The top frame is the `at:` line's place; the frames under it called it.
	for index in range(1, mini(stack.size(), STACK_FRAMES_MOST)):
		var frame: Dictionary = stack[index]
		_add_line("   [%d] %s" % [index, _linked(_escaped(_frame_text(frame["function"], frame["file"], frame["line"])))])
	if not warning:
		_count_error()


## A `debug_data` "error" as DebuggerMarshalls::OutputError serializes it:
## {message, file, function, line, warning, stack: [{file, function, line}]},
## or empty when the data is not one.
static func error_of(data: Array) -> Dictionary:
	if data.size() < 11:
		return {}
	var descr := str(data[8])
	var stack_size := int(data[10])
	var stack := []
	var at := 11
	while at + 2 < data.size() and stack.size() * 3 < stack_size:
		stack.append({"file": str(data[at]), "function": str(data[at + 1]), "line": int(data[at + 2])})
		at += 3
	return {
		"message": descr if descr != "" else str(data[7]),
		"file": str(data[4]),
		"function": str(data[5]),
		"line": int(data[6]),
		"warning": bool(data[9]),
		"stack": stack,
	}


static func _frame_text(function: String, file: String, line: int) -> String:
	var where := "%s:%d" % [file, line] if line > 0 else file
	return "%s (%s)" % [function, where] if function != "" else where


func _count_error() -> void:
	_errors += 1
	_run_errors += 1
	_show_count()


func _show_count() -> void:
	_count.text = "" if _errors == 0 else (FB_TEXT.OUTPUT_ONE_ERROR if _errors == 1 else FB_TEXT.OUTPUT_ERRORS.format({"count": _errors}))
	_debugger_button.visible = _debugger_shown and _errors > 0
	_empty.visible = _lines == 0


## `bbcode` as one line of the log, in a tone: the error or warning colour, or bold.
func _add_line(bbcode: String, tone: StringName = &"") -> void:
	var theme := EditorInterface.get_editor_theme()
	match tone:
		&"error":
			bbcode = "[color=#%s]%s[/color]" % [theme.get_color(&"error_color", &"Editor").to_html(false), bbcode]
		&"warning":
			bbcode = "[color=#%s]%s[/color]" % [theme.get_color(&"warning_color", &"Editor").to_html(false), bbcode]
		&"bold":
			bbcode = "[b]%s[/b]" % bbcode
	if _lines >= MOST_LINES:
		_log.remove_paragraph(0)
		_lines -= 1
	_log.append_text(bbcode + "\n")
	_lines += 1
	if _lines == 1:
		_show_count()


static func _escaped(text: String) -> String:
	return text.replace("[", "[lb]")


## Each `res://path:line` in an escaped line made a link to itself.
func _linked(escaped: String) -> String:
	var out := ""
	var from := 0
	for found in _path_pattern.search_all(escaped):
		out += escaped.substr(from, found.get_start() - from)
		var path := found.get_string()
		out += "[url=%s]%s[/url]" % [path, path]
		from = found.get_end()
	return out + escaped.substr(from)


func _on_meta_clicked(meta: Variant) -> void:
	var text := str(meta)
	if not text.begins_with("res://"):
		return
	var colon := text.rfind(":")
	var tail := text.substr(colon + 1) if colon > "res://".length() else ""
	if tail.is_valid_int():
		open_path.emit(text.substr(0, colon), int(tail))
	else:
		open_path.emit(text, 0)


## The Debugger in the bottom panel, as Godot's runner brings it forward.
func _open_debugger() -> void:
	var docks := EditorInterface.get_base_control().find_children("*", DEBUGGER_CLASS, true, false)
	if not docks.is_empty() and docks[0].has_method("make_visible"):
		docks[0].call("make_visible")


## Output's own font and size, and the editor's icons and panel.
func _wear_the_editor_theme() -> void:
	var theme := EditorInterface.get_editor_theme()
	_log.add_theme_font_override(&"normal_font", theme.get_font(&"output_source", &"EditorFonts"))
	_log.add_theme_font_override(&"bold_font", theme.get_font(&"output_source_bold", &"EditorFonts"))
	_log.add_theme_font_override(&"italics_font", theme.get_font(&"output_source_italic", &"EditorFonts"))
	_log.add_theme_font_override(&"mono_font", theme.get_font(&"output_source_mono", &"EditorFonts"))
	var size := theme.get_font_size(&"output_source_size", &"EditorFonts")
	for slot in [&"normal_font_size", &"bold_font_size", &"italics_font_size", &"mono_font_size"]:
		_log.add_theme_font_size_override(slot, size)
	_show_fold()
	_clear_button.icon = theme.get_icon(&"Clear", &"EditorIcons")
	_debugger_button.icon = theme.get_icon(&"Debug", &"EditorIcons")
	_count.add_theme_color_override(&"font_color", theme.get_color(&"error_color", &"Editor"))
	_empty.add_theme_color_override(&"font_color", theme.get_color(&"font_placeholder_color", &"Editor"))
	if theme.has_stylebox(&"panel", &"Panel"):
		_body.add_theme_stylebox_override(&"panel", theme.get_stylebox(&"panel", &"Panel"))
