@tool
extends Logger
## The errors Godot prints while a plugin is switched on, word for word, so
## the app can say why one did not load ("Unable to load addon script from
## path…"). Added with OS.add_logger for the length of the switch and removed
## after it; a logger runs on whichever thread printed, so the lines are
## guarded.

## Lines kept at most, so a plugin that prints in a loop stays one answer.
const MAX_LINES := 20

var lines: PackedStringArray = []
var _mutex := Mutex.new()


func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	_keep(rationale if not rationale.is_empty() else code)


func _log_message(message: String, error: bool) -> void:
	if error:
		_keep(message)


func _keep(text: String) -> void:
	var line := text.strip_edges()
	if line.is_empty():
		return
	_mutex.lock()
	if lines.size() < MAX_LINES:
		lines.append(line)
	_mutex.unlock()
