@tool
extends RefCounted
## What the editor's main thread is in the middle of, told to the app before
## the work starts. A main thread that is importing or loading a scene runs
## no frame and answers nothing until it is done, so an agent's request that
## gets no answer in time can only be told what the editor is doing if the
## editor said so first.
##
## `busy {doing: [{what, files?, kinds?}]}` is everything in progress, oldest
## first, sent and pushed onto the socket on every change. `alive {}` goes out
## about once a second while frames run: the app reads how long the editor has
## been quiet off the last one.
##
## An import is Godot's own to announce (`resources_reimporting`), and a scan
## is read off the filesystem each frame until `sources_changed`, which the
## editor emits once it has applied what the scan found. The plugin's own work
## is marked where it starts and ends, with `begin` and `end`.

const FB_TEXT := preload("text.gd")
const ALIVE_EVERY_MSEC := 1000
## An import names its most common extensions; the rest are counted as `other`.
const KINDS_NAMED := 6

var _host: EditorPlugin
var _doing: Array[Dictionary] = []
## When each piece of work in hand began, by its `what`, in this editor's
## clock. Work begun again while it is still going keeps its first start, as
## the app keeps it.
var _since := {}
var _next_alive_msec := 0


func _init(host: EditorPlugin) -> void:
	_host = host
	var filesystem := EditorInterface.get_resource_filesystem()
	# EditorFileSystem.resources_reimporting is Godot 4.3's.
	if filesystem.has_signal(&"resources_reimporting"):
		filesystem.connect(&"resources_reimporting", _on_importing)
	filesystem.resources_reimported.connect(_on_imported)
	filesystem.sources_changed.connect(_on_scan_applied)


func close() -> void:
	var filesystem := EditorInterface.get_resource_filesystem()
	if filesystem.has_signal(&"resources_reimporting") and filesystem.is_connected(&"resources_reimporting", _on_importing):
		filesystem.disconnect(&"resources_reimporting", _on_importing)
	if filesystem.resources_reimported.is_connected(_on_imported):
		filesystem.resources_reimported.disconnect(_on_imported)
	if filesystem.sources_changed.is_connected(_on_scan_applied):
		filesystem.sources_changed.disconnect(_on_scan_applied)
	_host = null


## `what` starts now: the app has been told by the time this returns.
func begin(what: String, detail: Dictionary = {}) -> void:
	var since: int = _since.get(what, Time.get_ticks_msec())
	_drop(what)
	_since[what] = since
	var part := {"what": what}
	part.merge(detail)
	_doing.append(part)
	_tell()


func end(what: String) -> void:
	if _drop(what):
		_tell()


## Every frame, from the plugin.
func poll() -> void:
	if not _is_doing("scan") and EditorInterface.get_resource_filesystem().is_scanning():
		begin("scan")
	var now := Time.get_ticks_msec()
	if now >= _next_alive_msec:
		_next_alive_msec = now + ALIVE_EVERY_MSEC
		_send("alive", {})


## The line to the app opened again: it is told afresh what is in progress.
func resend() -> void:
	_tell()


## Whether the editor's main thread has any work in hand that it has said.
func is_busy() -> bool:
	return not _doing.is_empty()


func _on_importing(files: PackedStringArray) -> void:
	begin("import", {"files": files.size(), "kinds": _kinds(files)})


func _on_imported(_files: PackedStringArray) -> void:
	end("import")


func _on_scan_applied(_sources_exist: bool) -> void:
	end("scan")


## The files' extensions by count, most first: `png:13 glb:1`. Never a name.
static func _kinds(files: PackedStringArray) -> String:
	var counts := {}
	for file in files:
		var extension := file.get_extension().to_lower()
		counts[extension] = int(counts.get(extension, 0)) + 1
	var extensions := counts.keys()
	var most_first := func(a: String, b: String) -> bool:
		return counts[a] > counts[b] if counts[a] != counts[b] else a < b
	extensions.sort_custom(most_first)
	var kinds := PackedStringArray()
	var other := 0
	for extension: String in extensions:
		if kinds.size() < KINDS_NAMED and _is_plain(extension):
			kinds.append("%s:%d" % [extension, counts[extension]])
		else:
			other += int(counts[extension])
	if other > 0:
		kinds.append("other:%d" % other)
	return " ".join(kinds)


## A short extension of letters and digits, which is all the app keeps.
static func _is_plain(extension: String) -> bool:
	if extension.is_empty() or extension.length() > 8:
		return false
	for index in extension.length():
		var code := extension.unicode_at(index)
		if not ((code >= 97 and code <= 122) or (code >= 48 and code <= 57)):
			return false
	return true


func _is_doing(what: String) -> bool:
	for part in _doing:
		if part["what"] == what:
			return true
	return false


func _drop(what: String) -> bool:
	_since.erase(what)
	for index in _doing.size():
		if _doing[index]["what"] == what:
			_doing.remove_at(index)
			return true
	return false


## The editor's work in words, the line the app's pages say too (editorBusy.ts):
## "Waiting for Godot · importing 13 files (png 12, glb 1) · 0:42", the import
## named whenever there is one, the clock since the oldest work began. Empty
## while the editor has nothing in hand.
func line() -> String:
	if _doing.is_empty():
		return ""
	var named: Dictionary = _doing[0]
	for part in _doing:
		if part["what"] == "import":
			named = part
	var now := Time.get_ticks_msec()
	var oldest := now
	for what: String in _since:
		oldest = mini(oldest, int(_since[what]))
	var seconds := floori((now - oldest) / 1000.0)
	return FB_TEXT.BUSY_LINE.format({"work": _phrase(named), "clock": "%d:%02d" % [seconds / 60, seconds % 60]})


## One piece of work in words: "importing 13 files (png 12, glb 1)".
static func _phrase(part: Dictionary) -> String:
	match String(part["what"]):
		"import":
			var files: int = part.get("files", -1)
			var counted: String = FB_TEXT.BUSY_ASSETS
			if files == 1:
				counted = FB_TEXT.BUSY_ONE_FILE.format({"count": files})
			elif files >= 0:
				counted = FB_TEXT.BUSY_FILES.format({"count": files})
			var kinds := PackedStringArray()
			for kind in String(part.get("kinds", "")).split(" ", false):
				kinds.append(kind.replace(":", " "))
			if kinds.is_empty():
				return FB_TEXT.BUSY_IMPORTING.format({"files": counted})
			return FB_TEXT.BUSY_IMPORTING_KINDS.format({"files": counted, "kinds": ", ".join(kinds)})
		"scan":
			return FB_TEXT.BUSY_SCANNING
		"reload":
			return FB_TEXT.BUSY_RELOADING
		"save":
			return FB_TEXT.BUSY_SAVING
	return String(part["what"]).replace("_", " ")


func _tell() -> void:
	_send("busy", {"doing": _doing})


func _send(what: String, body: Dictionary) -> void:
	if _host != null:
		_host.send_to_app_now(what, body)
