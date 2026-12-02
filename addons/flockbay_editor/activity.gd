@tool
extends RefCounted
## Seconds the editor's 2D and 3D views are actually used, written for the
## app (`.flockbay/builder-activity.json`, `flockbay.builderActivity.v1`), which
## turns them into `activeSeconds` on its editor presence rows.
##
## In front: the editor's 2D or 3D screen is showing and the editor window has
## the focus (the chat is another process's window, so time in the chat is not
## in front). Active: in front, and the view had input within the last
## minute, or a key or button is still held. Both are cumulative for the
## editor process and zeroed when it starts.

const PATH := "res://.flockbay/builder-activity.json"
const SCHEMA := "flockbay.builderActivity.v1"
## A second is active when the view was touched within the previous minute.
const IDLE_MS := 60000
const WRITE_MS := 5000
## One frame after a sleep or a stall must not add an hour.
const FRAME_CAP_S := 0.25

var _in_front_ms := 0.0
var _active_ms := 0.0
var _last_input_ms := 0
var _last_write_ms := 0
var _written := ""


func _init() -> void:
	_write(_now_ms())


## Any event that reached the view, except a key the system is repeating and
## a pointer that did not move: those arrive with nobody there.
func note_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	if event is InputEventMouseMotion and (event as InputEventMouseMotion).relative == Vector2.ZERO:
		return
	_last_input_ms = _now_ms()


func tick(delta: float, in_front: bool) -> void:
	var now := _now_ms()
	if in_front:
		var step := minf(delta, FRAME_CAP_S) * 1000.0
		if Input.is_anything_pressed():
			_last_input_ms = now
		_in_front_ms += step
		if _last_input_ms > 0 and now - _last_input_ms <= IDLE_MS:
			_active_ms += step
	if now - _last_write_ms >= WRITE_MS:
		_write(now)


## On the way out, so the last seconds are not lost.
func flush() -> void:
	_write(_now_ms())


func _write(now: int) -> void:
	_last_write_ms = now
	var active := int(_active_ms)
	var in_front := int(_in_front_ms)
	var key := "%d:%d" % [active, in_front]
	if key == _written:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.flockbay"))
	var temporary := PATH + ".partial"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"schemaVersion": SCHEMA,
		"activeMs": active,
		"inFrontMs": in_front,
		"atUnixMs": now,
	}))
	file.close()
	var directory := DirAccess.open("res://.flockbay")
	if directory == null:
		return
	directory.rename(temporary.get_file(), PATH.get_file())
	_written = key


static func _now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)
