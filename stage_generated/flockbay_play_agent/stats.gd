extends RefCounted

## Godot's performance monitors in the running game, as the editor's
## Debugger > Monitors tab reads them (Performance.get_monitor): every monitor
## the engine has, enumerated from ClassDB, so one a later Godot adds is read
## too; the root viewport's measured render time on the CPU and the GPU
## (RenderingServer); each audio bus's peak level, left and right, in dB
## (AudioServer, -200 for silence); and the game's own custom monitors. Each
## row names its group: time, memory, render, physics, navigation, audio,
## pipeline or custom. A group the game does not use reads zero, and is listed.
## Read now or over a span sampled on every frame, so a cost that lasts one
## frame is caught with no probe node in the game's scenes. Over a span each
## row also answers its change from the first frame to the last: the pipeline
## compilation counts are running totals, so their change is the shader and
## pipeline compiles the span caused.
##
## Which frame a value describes. The Raster counts (objects, primitives and
## draw calls, summed over every viewport the frame draws) and the render
## times are written while a frame is drawn, after its process step, so game
## code that reads them in _process gets the frame before. Here they are
## sampled at the next SceneTree.process_frame, once per frame drawn (when
## Engine.get_frames_drawn() has moved), so each sample is the drawn frame it
## describes and a frame not drawn (a hidden Game screen, a minimized window,
## a headless run) adds none. Every other monitor is sampled on every frame,
## drawn or not, paused or not.
##
## Godot updates Fps, Process and Physics Process once a second, Process and
## Physics Process as the slowest frame of that second, so a span also times
## every frame itself: the gap in Time.get_ticks_usec() from one process step
## to the next, which is the whole frame (its physics ticks, its process step,
## its draw and its wait). A frame is the span's when it began after the span
## did and the tree was not paused as it began; each keeps the game time and
## tick it began at. The answer's `frame_time` gives the p50, p95 and p99, the
## worst frame, the frames over a 60 Hz and a 30 Hz budget, and the ten worst
## with their moments. With `series`, every frame is also written as a row to
## .flockbay/stats/<time>.json.
##
## The run's own peaks are kept from its first frame, for game.ping: the node
## count, the Raster counts and the render times, each with the second of the
## run it came at. Those are counters Godot keeps, cheap to read on every
## frame; the memory monitors are read only while an agent asked for a span,
## since Video Mem is a total the rendering driver adds up when asked.

const TOPIC := "stats"
## The longest span one read samples, in seconds.
const MOST_SECONDS := 600.0
## The frame budgets at 60 Hz and 30 Hz, in ms.
const OVER_60_HZ_MS := 16.7
const OVER_30_HZ_MS := 33.3
## How many of a span's longest frames the answer names.
const WORST_KEPT := 10
## Where a span's frames are written, and what each row holds.
const SERIES_FOLDER := "res://.flockbay/stats"
const SERIES_SCHEMA := "flockbay.frameSeries.v1"
const SERIES_COLUMNS := ["seconds", "tick", "frame_ms", "render_cpu_ms", "render_gpu_ms", "primitives", "draw_calls"]
## The Monitors tab's own name for the monitors whose Performance constant
## reads differently, which the tab shows capitalized in its two parts, and
## the unit the answer gives each in (Godot gives times in seconds; the
## answer, in milliseconds). `drawn` marks a value a drawn frame writes;
## `run` one whose peak is kept for the whole run. Every other monitor is
## named from its constant (PHYSICS_2D_ACTIVE_OBJECTS is "Physics 2D > Active
## Objects") with the unit its name says.
const MONITORS := [
	{"name": "time/fps", "monitor": Performance.TIME_FPS, "unit": "fps"},
	{"name": "time/process", "monitor": Performance.TIME_PROCESS, "unit": "ms"},
	{"name": "time/physics_process", "monitor": Performance.TIME_PHYSICS_PROCESS, "unit": "ms"},
	{"name": "memory/static", "monitor": Performance.MEMORY_STATIC, "unit": "bytes"},
	{"name": "object/objects", "monitor": Performance.OBJECT_COUNT, "unit": "count"},
	{"name": "object/nodes", "monitor": Performance.OBJECT_NODE_COUNT, "unit": "count", "run": true},
	{"name": "object/orphan_nodes", "monitor": Performance.OBJECT_ORPHAN_NODE_COUNT, "unit": "count"},
	{"name": "raster/total_objects_drawn", "monitor": Performance.RENDER_TOTAL_OBJECTS_IN_FRAME, "unit": "count", "drawn": true, "run": true},
	{"name": "raster/total_primitives_drawn", "monitor": Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME, "unit": "count", "drawn": true, "run": true},
	{"name": "raster/total_draw_calls", "monitor": Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME, "unit": "count", "drawn": true, "run": true},
	{"name": "video/video_mem", "monitor": Performance.RENDER_VIDEO_MEM_USED, "unit": "bytes"},
	{"name": "video/texture_mem", "monitor": Performance.RENDER_TEXTURE_MEM_USED, "unit": "bytes"},
	{"name": "video/buffer_mem", "monitor": Performance.RENDER_BUFFER_MEM_USED, "unit": "bytes"},
]
## The root viewport's render times, after the monitors: RenderingServer
## measures them once StagePlayAgent turns measuring on for the root viewport,
## and reads them back from the GPU a frame or more late.
const RENDER_CPU_LABEL := "Root Viewport Render CPU"
const RENDER_GPU_LABEL := "Root Viewport Render GPU"
## Each monitor's group, by how its Performance constant begins.
const GROUPS := [["TIME_", "time"], ["MEMORY_", "memory"], ["OBJECT_", "memory"], ["RENDER_", "render"],
	["PHYSICS_", "physics"], ["NAVIGATION_", "navigation"], ["AUDIO_", "audio"], ["PIPELINE_", "pipeline"]]
## What a row reads.
enum Reads { MONITOR, RENDER_CPU, RENDER_GPU, BUS_PEAK, CUSTOM }
## AudioServer's level for silence.
const SILENCE_DB := -200.0

var _agent: Node
## Every row the game always has: each monitor, then the two render times.
## A row is {label, unit, group, drawn, run, reads, id, side?}. The audio
## buses and custom monitors are rows of their own, taken as a read asks.
var _fixed: Array[Dictionary] = []
## Engine.get_frames_drawn() at the last sample: a new frame was drawn when it
## has moved.
var _drawn_seen := 0
## The run's peaks, by row: the value (-1 until one is read) and the second
## of the run it came at; and the frames drawn since the run began.
var _run_peak := PackedFloat64Array()
var _run_peak_at := PackedFloat64Array()
var _run_drawn := 0
## The spans being sampled for reads still waiting.
var _spans: Array[Span] = []
## Time.get_ticks_usec() at the last process step, and the game time, tick
## and pause the frame that began there began with.
var _last_usec := 0
var _last_seconds := 0.0
var _last_tick := 0
var _last_paused := false
## The fixed rows a series row keeps.
var _primitives_row := -1
var _draw_calls_row := -1
var _cpu_row := -1
var _gpu_row := -1


func _init(agent: Node) -> void:
	_agent = agent
	var named := {}
	for row in MONITORS:
		named[int(row["monitor"])] = row
	for constant in ClassDB.class_get_enum_constants(&"Performance", &"Monitor"):
		var id := ClassDB.class_get_integer_constant(&"Performance", constant)
		if id < 0 or id >= Performance.MONITOR_MAX:
			continue
		var known: Dictionary = named.get(id, {})
		var tab_name: String = known.get("name", "")
		var label := ("%s > %s" % [tab_name.get_slice("/", 0).capitalize(), tab_name.get_slice("/", 1).capitalize()]) if not tab_name.is_empty() else _constant_label(constant)
		if id == Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME:
			_primitives_row = _fixed.size()
		elif id == Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME:
			_draw_calls_row = _fixed.size()
		_fixed.append({
			"label": label,
			"unit": known.get("unit", _constant_unit(constant)),
			"group": _group(constant),
			"drawn": bool(known.get("drawn", false)),
			"run": bool(known.get("run", false)),
			"reads": Reads.MONITOR,
			"id": id,
		})
	_cpu_row = _fixed.size()
	_fixed.append({"label": RENDER_CPU_LABEL, "unit": "ms", "group": "render", "drawn": true, "run": true, "reads": Reads.RENDER_CPU, "id": 0})
	_gpu_row = _fixed.size()
	_fixed.append({"label": RENDER_GPU_LABEL, "unit": "ms", "group": "render", "drawn": true, "run": true, "reads": Reads.RENDER_GPU, "id": 0})
	_run_peak.resize(_fixed.size())
	_run_peak.fill(-1.0)
	_run_peak_at.resize(_fixed.size())
	_drawn_seen = Engine.get_frames_drawn()
	agent.get_tree().process_frame.connect(_sample)


func handle(verb: String, params: Dictionary) -> Variant:
	if verb != "read":
		return _agent.failure("unknown_method", "The running game's stats answer read, not '%s'." % verb)
	var series := bool(params.get("series", false))
	if not params.has("seconds"):
		if series:
			return _agent.failure("bad_value", "series writes every frame of a span: pass seconds too. Nothing was read.")
		return _answer(null)
	var given: Variant = params["seconds"]
	if not (given is float or given is int) or float(given) <= 0.0 or float(given) > MOST_SECONDS:
		return _agent.failure("bad_value", "seconds is how long to sample, more than 0 and at most %d. Nothing was read." % int(MOST_SECONDS))
	var span := span_begin(series)
	# Real seconds, counted while the game is paused and whatever its time scale.
	await _agent.get_tree().create_timer(float(given), true, false, true).timeout
	return span_end(span)


## Starts sampling a span, for a read with seconds or a timeline that asks
## for stats; `series` keeps every frame for the file span_end writes.
func span_begin(series: bool) -> Span:
	var span := Span.new(_every_row())
	span.series = series
	var time: Object = _agent.handler("time")
	if time != null:
		span.from = time.stamp()
	_spans.append(span)
	return span


## Stops sampling the span and answers what it came to, as a read with
## seconds does.
func span_end(span: Span) -> Dictionary:
	_spans.erase(span)
	return _answer(span)


## The run's peaks so far, for game.ping: `{drawn, seconds, peaks: [{label,
## unit, value, at}]}`, `at` in seconds into the run. A value no frame has
## given yet is left out.
func run_peaks() -> Dictionary:
	var peaks := []
	for index in _fixed.size():
		var row: Dictionary = _fixed[index]
		if bool(row["run"]) and _run_peak[index] >= 0.0:
			peaks.append({
				"label": row["label"],
				"unit": row["unit"],
				"value": _rounded(_run_peak[index], row["unit"]),
				"at": snappedf(_run_peak_at[index], 0.01),
			})
	return {
		"drawn": _run_drawn,
		"seconds": snappedf(Time.get_ticks_msec() / 1000.0, 0.01),
		"peaks": peaks,
	}


## Every value now, and with a span its minimum, peak (and when, in seconds
## into the span), average and change from the first frame to the last; the
## span's frames, drawn frames and paused frames, and who paused it; the run's
## peaks; and the game's time state.
func _answer(span: Span) -> Dictionary:
	var asked: Array[Dictionary] = span.rows if span != null else _every_row()
	var now := _read(asked, false)
	var rows := []
	for index in asked.size():
		var unit: String = asked[index]["unit"]
		var row := {"label": asked[index]["label"], "unit": unit, "group": asked[index]["group"], "now": _rounded(now[index], unit)}
		if bool(asked[index]["drawn"]):
			row["drawn"] = true
		if span != null and span.counted[index] > 0:
			row["low"] = _rounded(span.low[index], unit)
			row["peak"] = _rounded(span.high[index], unit)
			row["peak_at"] = snappedf(span.high_at_msec[index] / 1000.0, 0.01)
			row["average"] = snappedf(span.total[index] / span.counted[index], 0.01)
			if unit != "dB":
				row["change"] = _rounded(span.last[index] - span.first[index], unit)
		rows.append(row)
	var answer := {"rows": rows, "run": run_peaks()}
	if span != null:
		# The moment of the game the span began at; the agent stamps where it
		# ended, as the answer is sent.
		if span.from != null:
			answer["from"] = span.from
		answer["span"] = {
			"seconds": snappedf((Time.get_ticks_msec() - span.began_msec) / 1000.0, 0.01),
			"frames": span.frames,
			"drawn": span.drawn,
			"paused_frames": span.paused_frames,
			"paused_by": span.paused_by,
		}
		answer["frame_time"] = _frame_time(span)
		if span.series:
			answer["series"] = _write_series(span)
	var time: Object = _agent.handler("time")
	if time != null:
		answer["time"] = time.state()
	return answer


## One frame's samples, at the start of its process step: the run's peaks
## always, every value for the spans being read. The drawn-frame values only
## when a frame was drawn since the last sample.
func _sample() -> void:
	# The frame that ends here began at the last step.
	var now_usec := Time.get_ticks_usec()
	var began_usec := _last_usec
	var frame_ms := (now_usec - began_usec) / 1000.0
	var frame_seconds := _last_seconds
	var frame_tick := _last_tick
	var frame_paused := _last_paused
	_last_usec = now_usec
	var drawn := Engine.get_frames_drawn()
	var new_draw := drawn != _drawn_seen
	_drawn_seen = drawn
	var run_seconds := Time.get_ticks_msec() / 1000.0
	if new_draw:
		_run_drawn += 1
	# A frame drawn with a node picture drew the world a second time, through
	# the picture's own camera, and the Raster counts add up every viewport a
	# frame draws: that frame's drawn values are not the game's, and are left out.
	var pictures: Object = _agent.handler("see")
	var game_draw: bool = new_draw and (pictures == null or pictures.view_drawn_frame != drawn)
	var values := _read(_fixed, _spans.is_empty())
	for index in _fixed.size():
		var fixed: Dictionary = _fixed[index]
		if not bool(fixed["run"]) or (bool(fixed["drawn"]) and not game_draw):
			continue
		if values[index] > _run_peak[index]:
			_run_peak[index] = values[index]
			_run_peak_at[index] = run_seconds
	if _spans.is_empty():
		return
	var paused := _agent.get_tree().paused
	var time_now: Object = _agent.handler("time")
	if time_now != null:
		_last_seconds = time_now.game_seconds()
		_last_tick = time_now.tick()
	_last_paused = paused
	# Who holds the pause is asked only as a span sees one begin: the time
	# handler reads a file to know whether the Game screen shows the game.
	var reasons: Variant = null
	for span in _spans:
		if paused and not span.was_paused and reasons == null:
			var time: Object = _agent.handler("time")
			reasons = time.paused_by() if time != null else []
		var all := values.duplicate()
		all.append_array(_read(span.taken, false))
		span.add(all, new_draw, game_draw, paused, reasons if reasons != null else [])
		if began_usec >= span.began_usec and not frame_paused:
			var row: Array = []
			if span.series:
				row = [snappedf(frame_seconds, 0.0001), frame_tick, snappedf(frame_ms, 0.001),
					snappedf(values[_cpu_row], 0.001), snappedf(values[_gpu_row], 0.001),
					values[_primitives_row] if _primitives_row >= 0 else 0.0, values[_draw_calls_row] if _draw_calls_row >= 0 else 0.0]
			span.add_frame(frame_ms, frame_seconds, frame_tick, row)


## The span's frame times: percentiles by nearest rank, the worst, the frames
## over each budget and the longest ten with their moments.
func _frame_time(span: Span) -> Dictionary:
	var count := span.frame_ms.size()
	if count == 0:
		return {"frames": 0}
	var sorted := span.frame_ms.duplicate()
	sorted.sort()
	var total := 0.0
	for ms in sorted:
		total += ms
	return {
		"frames": count,
		"p50": _ranked(sorted, 0.50),
		"p95": _ranked(sorted, 0.95),
		"p99": _ranked(sorted, 0.99),
		"worst": snappedf(sorted[count - 1], 0.001),
		"average": snappedf(total / count, 0.001),
		"over_16_7_ms": span.over_60_hz,
		"over_33_3_ms": span.over_30_hz,
		"worst_frames": span.worst,
	}


static func _ranked(sorted: PackedFloat64Array, share: float) -> float:
	var at := clampi(ceili(share * sorted.size()) - 1, 0, sorted.size() - 1)
	return snappedf(sorted[at], 0.001)


## Writes the span's frames as rows, and answers where, relative to the game's
## folder, or why it could not.
func _write_series(span: Span) -> Dictionary:
	var folder := ProjectSettings.globalize_path(SERIES_FOLDER)
	var made := DirAccess.make_dir_recursive_absolute(folder)
	if made != OK and not DirAccess.dir_exists_absolute(folder):
		return {"failed": "The folder %s could not be made (%s)." % [folder, error_string(made)]}
	var name := "%s-%03d.json" % [Time.get_datetime_string_from_system(false, false).replace(":", "-"), Time.get_ticks_msec() % 1000]
	var file := FileAccess.open(folder.path_join(name), FileAccess.WRITE)
	if file == null:
		return {"failed": "%s could not be written (%s)." % [folder.path_join(name), error_string(FileAccess.get_open_error())]}
	file.store_string(JSON.stringify({"schemaVersion": SERIES_SCHEMA, "columns": SERIES_COLUMNS, "from": span.from, "rows": span.series_rows}))
	file.close()
	return {"path": ".flockbay/stats/" + name, "rows": span.series_rows.size(), "columns": SERIES_COLUMNS}


## Each row's value as it reads now, in the answer's units; with `run_only`,
## only the rows whose run peak is kept (the others read 0).
func _read(rows: Array[Dictionary], run_only: bool) -> PackedFloat64Array:
	var values := PackedFloat64Array()
	values.resize(rows.size())
	var viewport := _agent.get_viewport().get_viewport_rid()
	for index in rows.size():
		var row: Dictionary = rows[index]
		if run_only and not bool(row["run"]):
			continue
		match int(row["reads"]):
			Reads.MONITOR:
				var value := Performance.get_monitor(int(row["id"]))
				values[index] = value * 1000.0 if row["unit"] == "ms" else value
			Reads.RENDER_CPU:
				values[index] = RenderingServer.viewport_get_measured_render_time_cpu(viewport)
			Reads.RENDER_GPU:
				values[index] = RenderingServer.viewport_get_measured_render_time_gpu(viewport)
			Reads.BUS_PEAK:
				var bus := AudioServer.get_bus_index(String(row["id"]))
				if bus < 0:
					values[index] = SILENCE_DB
				elif int(row["side"]) == 0:
					values[index] = AudioServer.get_bus_peak_volume_left_db(bus, 0)
				else:
					values[index] = AudioServer.get_bus_peak_volume_right_db(bus, 0)
			Reads.CUSTOM:
				var name := StringName(String(row["id"]))
				var custom: Variant = Performance.get_custom_monitor(name) if Performance.has_custom_monitor(name) else 0.0
				values[index] = float(custom) if (custom is int or custom is float) else 0.0
	return values


## The fixed rows, then those a read takes as it begins.
func _every_row() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	rows.append_array(_fixed)
	rows.append_array(_taken_rows())
	return rows


## The rows a read takes as it begins, beyond the fixed ones: each audio
## bus's peak, left and right, and each custom monitor the game added.
func _taken_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for bus in AudioServer.bus_count:
		var bus_name := AudioServer.get_bus_name(bus)
		for side in 2:
			rows.append({
				"label": "Audio > %s Peak %s" % [bus_name, "Left" if side == 0 else "Right"],
				"unit": "dB", "group": "audio", "drawn": false, "run": false,
				"reads": Reads.BUS_PEAK, "id": bus_name, "side": side,
			})
	for name in Performance.get_custom_monitor_names():
		rows.append({
			"label": "Custom > %s" % name, "unit": "value", "group": "custom", "drawn": false, "run": false,
			"reads": Reads.CUSTOM, "id": String(name),
		})
	return rows


## A monitor's label from its Performance constant: PHYSICS_2D_ACTIVE_OBJECTS
## is "Physics 2D > Active Objects".
static func _constant_label(constant: String) -> String:
	var words := constant.split("_")
	var section := words[0].capitalize()
	var rest := 1
	if words.size() > 2 and words[1].length() == 2 and words[1].ends_with("D") and words[1].left(1).is_valid_int():
		section += " " + words[1]
		rest = 2
	return "%s > %s" % [section, "_".join(words.slice(rest)).capitalize()]


## A monitor's unit from its Performance constant: Godot gives times (the
## TIME_ monitors, a latency) in seconds, which the answer gives in ms, and
## memory in bytes.
static func _constant_unit(constant: String) -> String:
	if constant.begins_with("TIME_") or constant.ends_with("_LATENCY"):
		return "ms"
	if constant.begins_with("MEMORY_") or constant.ends_with("_MEM_USED"):
		return "bytes"
	return "count"


static func _group(constant: String) -> String:
	for entry in GROUPS:
		if constant.begins_with(entry[0]):
			return entry[1]
	return "other"


static func _rounded(value: float, unit: String) -> float:
	match unit:
		"ms", "value":
			return snappedf(value, 0.001)
		"dB":
			return snappedf(value, 0.1)
	return roundf(value)


## The running minimum, peak and total of every value over one read's span.
class Span:
	extends RefCounted

	var began_msec := Time.get_ticks_msec()
	var began_usec := Time.get_ticks_usec()
	## The rows it reads: the fixed ones, then those it took as it began.
	var rows: Array[Dictionary] = []
	var taken: Array[Dictionary] = []
	## The moment of the game it began at, on the time handler's clock.
	var from: Variant = null
	## Every frame's time, in ms; the frames over each budget; the longest
	## WORST_KEPT, longest first, as {ms, seconds, tick}; and with `series`,
	## every frame's row.
	var series := false
	var frame_ms := PackedFloat64Array()
	var over_60_hz := 0
	var over_30_hz := 0
	var worst: Array = []
	var series_rows: Array = []
	var frames := 0
	var drawn := 0
	var paused_frames := 0
	## Every reason the tree was paused for, as the time handler names them,
	## gathered each time a pause begins.
	var paused_by := []
	var was_paused := false
	var low := PackedFloat64Array()
	var high := PackedFloat64Array()
	var high_at_msec := PackedInt64Array()
	var total := PackedFloat64Array()
	var counted := PackedInt64Array()
	var first := PackedFloat64Array()
	var last := PackedFloat64Array()

	func _init(read: Array[Dictionary]) -> void:
		rows = read
		for row in read:
			if int(row["reads"]) in [Reads.BUS_PEAK, Reads.CUSTOM]:
				taken.append(row)
		var count := read.size()
		low.resize(count)
		high.resize(count)
		high_at_msec.resize(count)
		total.resize(count)
		counted.resize(count)
		first.resize(count)
		last.resize(count)

	## One frame of the span, timed, with the game time and tick it began at.
	func add_frame(ms: float, seconds: float, tick: int, row: Array) -> void:
		frame_ms.append(ms)
		if ms > OVER_60_HZ_MS:
			over_60_hz += 1
		if ms > OVER_30_HZ_MS:
			over_30_hz += 1
		if worst.size() < WORST_KEPT or ms > float(worst.back()["ms"]):
			var at := worst.size()
			while at > 0 and ms > float(worst[at - 1]["ms"]):
				at -= 1
			worst.insert(at, {"ms": snappedf(ms, 0.001), "seconds": snappedf(seconds, 0.001), "tick": tick})
			if worst.size() > WORST_KEPT:
				worst.pop_back()
		if series:
			series_rows.append(row)

	## One frame's values. `new_draw` says a frame was drawn since the last;
	## `game_draw` that its drawn values are the game's own, so they count.
	func add(values: PackedFloat64Array, new_draw: bool, game_draw: bool, paused: bool, reasons: Array) -> void:
		frames += 1
		if new_draw:
			drawn += 1
		if paused:
			paused_frames += 1
			if not was_paused:
				for reason in reasons:
					if reason not in paused_by:
						paused_by.append(reason)
		was_paused = paused
		var at := Time.get_ticks_msec() - began_msec
		for index in values.size():
			if bool(rows[index]["drawn"]) and not game_draw:
				continue
			var value := values[index]
			if counted[index] == 0:
				first[index] = value
			last[index] = value
			if counted[index] == 0 or value < low[index]:
				low[index] = value
			if counted[index] == 0 or value > high[index]:
				high[index] = value
				high_at_msec[index] = at
			total[index] += value
			counted[index] += 1
