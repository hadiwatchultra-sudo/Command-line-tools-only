@tool
extends RefCounted
## The editor's line to the app: one WebSocket to the app's bridge on
## loopback. Frames follow the bridge contract; the app's half is
## desktop-app/src-tauri/src/bridge/. This file is transport only — what a
## message does is plugin.gd's business.

## Every `{"editor":{<what>:<body>}}` frame the app sends.
signal received(what: String, body: Dictionary)
## The app answered the hellos: the line is the Flockbay app's. Anything the
## app must hear again after a reconnect (the Game panel's rectangle) is
## re-sent on this.
signal opened

const RECONNECT_SECONDS := 2
## The bridge's refusals (desktop-app/src-tauri/src/bridge/server.rs), by
## code and the reason it closes with: a bad hello (4001), a newer editor took
## this one's place (4002). None of them changes by asking again — and asking
## again after 4002 would take the place back from the newer editor, which
## would take it back, every two seconds. A close with any other reason is not
## the bridge's (another program can hold the port), and is asked again.
const FINAL_CLOSES := {4001: "hello_refused", 4002: "editor_replaced"}
## The longest an open socket may go without the app's answer to the hellos.
## A socket that does not get one is another program's, and is closed and
## asked again.
const HELLO_ANSWER_MSEC := 10000
## An agent's answers can carry a picture of the editor's view, and its
## requests a whole script; Godot's 64 KiB default holds neither.
const OUTBOUND_BUFFER_BYTES := 16 * 1024 * 1024
const INBOUND_BUFFER_BYTES := 4 * 1024 * 1024

var _url := ""
var _token := ""
var _chat_id := ""
var _peer: WebSocketPeer = null
var _open := false
## The app answered the hellos on the socket open now.
var _linked := false
var _opened_at_msec := 0
var _retry_at_msec := 0
var _stopped := false


func _init(port: String, token: String, chat_id: String) -> void:
	_url = "ws://127.0.0.1:%s/bridge" % port
	_token = token
	_chat_id = chat_id


## Call every frame: connects, reconnects every two seconds while closed,
## sends the hellos on open, and hands every frame from the app to `received`.
func poll() -> void:
	if _stopped:
		return
	if _peer == null:
		if Time.get_ticks_msec() >= _retry_at_msec:
			_connect()
		return
	_peer.poll()
	var state := _peer.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN and not _open:
		_open = true
		_opened_at_msec = Time.get_ticks_msec()
		_say_hello()
	if _open and not _linked and Time.get_ticks_msec() - _opened_at_msec >= HELLO_ANSWER_MSEC:
		print("flockbay_editor: %s did not answer as the Flockbay app in %d s; reconnecting" % [_url, int(HELLO_ANSWER_MSEC / 1000.0)])
		_peer.close(1000, "no hello")
		_peer = null
		_open = false
		_retry_at_msec = Time.get_ticks_msec() + RECONNECT_SECONDS * 1000
		return
	if state == WebSocketPeer.STATE_OPEN or state == WebSocketPeer.STATE_CLOSING:
		while _peer.get_available_packet_count() > 0:
			var packet := _peer.get_packet()
			if _peer.was_string_packet():
				_handle(packet.get_string_from_utf8())
	elif state == WebSocketPeer.STATE_CLOSED:
		var code := _peer.get_close_code()
		var reason := _peer.get_close_reason()
		var was_open := _linked
		_peer = null
		_open = false
		_linked = false
		if FINAL_CLOSES.get(code, null) == reason:
			_stopped = true
			print("flockbay_editor: the app closed the line with %d (%s); not reconnecting" % [code, reason])
			return
		if was_open:
			print("flockbay_editor: the line to the app closed (%d %s); reconnecting every %d s" % [code, reason, RECONNECT_SECONDS])
		else:
			# Every connect that fails is in the log: an editor that never
			# reaches the app says why there.
			print("flockbay_editor: could not connect to %s (%d %s); retrying in %d s" % [_url, code, reason, RECONNECT_SECONDS])
		_retry_at_msec = Time.get_ticks_msec() + RECONNECT_SECONDS * 1000


## Whether the line is up: the socket is open and the app answered its hellos.
func is_open() -> bool:
	return _linked


## Sends `{"editor":{<what>:<body>}}`. False when the line is not up: the
## frame is dropped, not queued — the caller re-sends state on `opened`.
func send_editor(what: String, body: Dictionary) -> bool:
	return _linked and _send({"editor": {what: body}})


## Pushes queued frames onto the socket now, for a frame that has to leave
## before the process does (`closing`).
func flush() -> void:
	if _peer != null:
		_peer.poll()


func close() -> void:
	_stopped = true
	if _peer != null:
		_peer.close(1000, "editor plugin stopped")
		_peer.poll()
	_peer = null
	_open = false
	_linked = false


func _connect() -> void:
	_peer = WebSocketPeer.new()
	_peer.outbound_buffer_size = OUTBOUND_BUFFER_BYTES
	_peer.inbound_buffer_size = INBOUND_BUFFER_BYTES
	_open = false
	_linked = false
	var error := _peer.connect_to_url(_url)
	if error != OK:
		_peer = null
		_retry_at_msec = Time.get_ticks_msec() + RECONNECT_SECONDS * 1000
		print("flockbay_editor: cannot open %s (%s); retrying" % [_url, error_string(error)])


func _say_hello() -> void:
	_send({"hello": {"token": _token, "role": "editor", "chatId": _chat_id}})
	_send({"editor": {"hello": {
		"pid": OS.get_process_id(),
		"hwnd": DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, 0),
	}}})
	# On the socket now, not with the next frame's poll: the hello is the
	# editor's open, and work the editor defers until it can then run without
	# holding it back.
	flush()


func _send(frame: Dictionary) -> bool:
	if _peer == null or _peer.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	return _peer.send_text(JSON.stringify(frame)) == OK


func _handle(text: String) -> void:
	var frame: Variant = JSON.parse_string(text)
	if not (frame is Dictionary):
		print("flockbay_editor: a frame from the app that is not a JSON object: %s" % text.left(200))
		return
	var dict: Dictionary = frame
	if dict.has("hello"):
		var hello: Variant = dict["hello"]
		if hello is Dictionary and bool((hello as Dictionary).get("ok", false)) and not _linked:
			print("flockbay_editor: connected to the app %s" % str((hello as Dictionary).get("version", "")))
			_linked = true
			opened.emit()
		return
	# Nothing else counts before the app's answer to the hellos.
	if not _linked:
		return
	if not dict.has("editor") or not (dict["editor"] is Dictionary):
		return
	var messages: Dictionary = dict["editor"]
	for what: Variant in messages:
		var body: Variant = messages[what]
		received.emit(str(what), body if body is Dictionary else {})
