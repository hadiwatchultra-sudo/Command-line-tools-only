@tool
extends Logger
## Collects the errors Godot reports while it is installed, with their file
## and line, so a request can hand them back instead of leaving them in the
## editor's log. Godot may log from any thread, so collection is locked.
##
## `_log_error`'s arguments are Godot 4.7.2's.

var _mutex := Mutex.new()
var _errors: Array[Dictionary] = []


func _log_error(function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	var message := rationale if rationale != "" else code
	var severity := "warning" if error_type == ERROR_TYPE_WARNING else "error"
	_mutex.lock()
	_errors.append({
		"severity": severity,
		"message": message,
		"file": file,
		"line": line,
		"function": function,
		"kind": ["error", "warning", "script", "shader"][clampi(error_type, 0, 3)],
	})
	_mutex.unlock()


func _log_message(_message: String, _error: bool) -> void:
	pass


## Everything collected since the last take, oldest first.
func take() -> Array[Dictionary]:
	_mutex.lock()
	var out := _errors.duplicate()
	_errors.clear()
	_mutex.unlock()
	return out
