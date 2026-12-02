@tool
extends Logger
## Everything Godot logs while it is installed, for an EditorScript's run
## (editor_script.gd): printed lines, and errors and warnings with the script's
## own file and line where Godot knows them. Godot may log from any thread, so
## collection is locked. Made through FbCompat.new_capture: Logger is Godot
## 4.5's, and an older editor runs the script without this.
##
## `_log_error`'s arguments are Godot 4.7.2's.

var _mutex := Mutex.new()
var lines: Array[String] = []
var dropped_lines := 0
var errors: Array[Dictionary] = []
var dropped_errors := 0
## The add-on's own folder: frames in it are the run's, not the script's.
var own_folder := ""
## The most lines and errors kept; past them each is counted as dropped.
var lines_most := 0
var errors_most := 0


func _log_message(message: String, _error: bool) -> void:
	_mutex.lock()
	for line in message.trim_suffix("\n").split("\n"):
		if lines.size() < lines_most:
			lines.append(line)
		else:
			dropped_lines += 1
	_mutex.unlock()


func _log_error(function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	var where_file := file
	var where_line := line
	# push_error, push_warning and an engine call that failed report the
	# engine's own source; the first frame of the game's own script says
	# where it came from. A parse error already names the script.
	if not file.begins_with("res://"):
		for backtrace in script_backtraces:
			if backtrace == null:
				continue
			for frame in backtrace.get_frame_count():
				var frame_file := backtrace.get_frame_file(frame)
				if frame_file.begins_with("res://") and not frame_file.begins_with(own_folder):
					where_file = frame_file
					where_line = backtrace.get_frame_line(frame)
					break
			if where_file != file:
				break
	var entry := {
		"severity": "warning" if error_type == ERROR_TYPE_WARNING else "error",
		"message": rationale if rationale != "" else code,
		"file": where_file,
		"line": where_line,
		"function": function,
	}
	_mutex.lock()
	if errors.size() < errors_most:
		errors.append(entry)
	else:
		dropped_errors += 1
	_mutex.unlock()
