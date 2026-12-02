extends RefCounted

## What the running game sounds like, for an agent that cannot hear: the Master
## bus recorded over a span, as the samples the game mixed.
##
## An AudioEffectCapture is added at the end of the Master bus for the span and
## taken off after it, so it records what every bus sends there, after the
## Master bus's own effects and before its volume, which the answer carries
## beside it (`master`). The frames are taken out of the effect's ring buffer
## on every process frame and written as they come, raw stereo frames of
## 32-bit floats, to a file under .flockbay/audio/. The game measures nothing:
## the app's tool reads that file, works out the levels, the clipping, the
## loudness and where each sound begins, and removes it.
##
## Godot mixes every bus in blocks, one stereo pair of the output at a time. A
## stereo output has one pair. A surround output has several, and the effect
## writes each pair's block into the one buffer, one after another, so the
## file holds them in that order; `pairs` says how many, and the reader takes
## them apart.
##
## Audio is mixed at the speed of a clock on the wall, whatever the game's
## time does. A span is therefore real seconds, and the answer carries the
## moments of the game it began and ended at (`from`, `at`), so a reader sees
## when game time was paused, scaled or stepped and the two did not keep step.
## A headless run steps its game time and has no audio output, so it is not
## recorded at all.
##
## Classes and behaviour are Godot 4.7.2's.

const TOPIC := "audio"
## The longest span one recording covers, in real seconds.
const MOST_SECONDS := 120.0
## How much audio the effect's ring buffer holds for each stereo pair, in
## seconds: the longest the game's main thread can stall before frames are
## dropped, which the answer counts (`discarded`).
const RING_SECONDS := 4.0
## The Master bus, which Godot keeps first.
const MASTER_BUS := 0
const FOLDER := "res://.flockbay/audio"
const RAW_EXTENSION := "f32"
## A file of raw frames this old was never read (the call that asked for it
## gave up first), and is removed as a run starts.
const UNREAD_AFTER_SECONDS := 600

## One recording being made.
class Span:
	var effect: AudioEffectCapture
	var file: FileAccess
	var path := ""
	var frames := 0
	var bytes_per_frame := 0
	var pairs := 1
	var began_usec := 0
	var from: Variant = null
	## The process frames the span saw, and those the tree was paused on.
	var polls := 0
	var paused_polls := 0

var _agent: Node
var _spans: Array[Span] = []
var _count := 0


func _init(agent: Node) -> void:
	_agent = agent
	agent.get_tree().process_frame.connect(_drain)
	_remove_unread()


## Removes the files of raw frames nobody read. A recording a person asked to
## keep is a .wav beside them, and is left alone.
static func _remove_unread() -> void:
	var folder := ProjectSettings.globalize_path(FOLDER)
	if not DirAccess.dir_exists_absolute(folder):
		return
	var now := Time.get_unix_time_from_system()
	for file in DirAccess.get_files_at(folder):
		var path := folder.path_join(file)
		if file.get_extension() == RAW_EXTENSION and now - FileAccess.get_modified_time(path) > UNREAD_AFTER_SECONDS:
			DirAccess.remove_absolute(path)


func handle(verb: String, params: Dictionary) -> Variant:
	if verb != "record":
		return _agent.failure("unknown_method", "The running game's audio answers record, not '%s'." % verb)
	var given: Variant = params.get("seconds")
	if not (given is float or given is int) or float(given) <= 0.0 or float(given) > MOST_SECONDS:
		return _agent.failure("bad_value", "seconds is how long to record, more than 0 and at most %d. Nothing was recorded." % int(MOST_SECONDS))
	var span: Variant = span_begin()
	if not (span is Span):
		return span
	# Real seconds, counted while the game is paused and whatever its time scale.
	await _agent.get_tree().create_timer(float(given), true, false, true).timeout
	return span_end(span)


## Starts recording the Master bus, for a record with seconds or a timeline
## that asks for audio. Answers the span, or the failure that says why
## nothing is recorded.
func span_begin() -> Variant:
	if DisplayServer.get_name() == "headless":
		return _agent.failure("no_audio_output", "A headless run steps its game time and has no audio output, so its sound is not in step with it and is not recorded. Start the game with flockbay_play and record there. Nothing was recorded.")
	var span := Span.new()
	_count += 1
	var folder := ProjectSettings.globalize_path(FOLDER)
	DirAccess.make_dir_recursive_absolute(folder)
	span.path = folder.path_join("%d_%d_%d.%s" % [OS.get_process_id(), Time.get_ticks_msec(), _count, RAW_EXTENSION])
	span.file = FileAccess.open(span.path, FileAccess.WRITE)
	if span.file == null:
		return _agent.failure("not_written", "The recording's file could not be opened at %s (%s). Nothing was recorded." % [span.path, error_string(FileAccess.get_open_error())])
	span.pairs = maxi(AudioServer.get_bus_channels(MASTER_BUS), 1)
	span.effect = AudioEffectCapture.new()
	# Set before the bus instantiates the effect: the buffer is sized then.
	span.effect.buffer_length = RING_SECONDS * span.pairs
	var time: Object = _agent.handler("time")
	if time != null:
		span.from = time.stamp()
	span.began_usec = Time.get_ticks_usec()
	AudioServer.add_bus_effect(MASTER_BUS, span.effect)
	_spans.append(span)
	return span


## Stops the recording and answers `{capture, frames, bytes_per_frame,
## mix_rate, pairs, pairs_changed, discarded, seconds, polls, paused_polls,
## master, driver, from?}`: the file of raw frames and what a reader needs to
## take it apart.
func span_end(span: Span) -> Dictionary:
	_spans.erase(span)
	_take(span)
	for index in AudioServer.get_bus_effect_count(MASTER_BUS):
		if AudioServer.get_bus_effect(MASTER_BUS, index) == span.effect:
			AudioServer.remove_bus_effect(MASTER_BUS, index)
			break
	# What the mixer wrote between the last look and the effect coming off.
	_take(span)
	span.file.close()
	var answer := {
		"capture": span.path,
		"frames": span.frames,
		"bytes_per_frame": span.bytes_per_frame,
		"mix_rate": AudioServer.get_mix_rate(),
		"pairs": span.pairs,
		# The output's layout changed under the recording (another device, or
		# a movie's own layout coming in on its first frames): the file holds
		# blocks for both layouts, and a reader cannot take them apart.
		"pairs_changed": maxi(AudioServer.get_bus_channels(MASTER_BUS), 1) != span.pairs,
		"discarded": span.effect.get_discarded_frames(),
		"seconds": snappedf((Time.get_ticks_usec() - span.began_usec) / 1000000.0, 0.001),
		"polls": span.polls,
		"paused_polls": span.paused_polls,
		"master": {
			"volume_db": snappedf(AudioServer.get_bus_volume_db(MASTER_BUS), 0.01),
			"mute": AudioServer.is_bus_mute(MASTER_BUS),
		},
		"driver": str(AudioServer.call(&"get_driver_name")) if AudioServer.has_method(&"get_driver_name") else "",
	}
	if span.from != null:
		answer["from"] = span.from
	return answer


## Removes a recording's file, for a span whose answer nobody will read.
func forget(recorded: Dictionary) -> void:
	var path := str(recorded.get("capture", ""))
	if not path.is_empty() and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## Once a frame: every recording takes what the mixer has written since.
func _drain() -> void:
	if _spans.is_empty():
		return
	var paused := _agent.get_tree().paused
	for span in _spans:
		span.polls += 1
		if paused:
			span.paused_polls += 1
		_take(span)


## Moves the frames waiting in the effect's buffer to the span's file.
static func _take(span: Span) -> void:
	var waiting := span.effect.get_frames_available()
	if waiting <= 0:
		return
	var taken := span.effect.get_buffer(waiting)
	if taken.is_empty():
		return
	var bytes := taken.to_byte_array()
	span.bytes_per_frame = bytes.size() / taken.size()
	span.file.store_buffer(bytes)
	span.frames += taken.size()
