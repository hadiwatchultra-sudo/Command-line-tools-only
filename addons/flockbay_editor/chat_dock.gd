@tool
extends EditorDock
## The chat: the app's bundle, served on loopback, in the editor's WebView,
## as a dock: the editor's left column in Beginner and Simple, and in Full a
## dock like any of Godot's (`set_free`). It also answers the page's file
## dialogs (page_dialogs.gd) and passes on its asks for one of the editor's
## screens, neither of which crosses the socket: the page asks over the
## WebView's IPC.

## The chat could not start: `code` is the WebView extension's reason
## (`webview_failed`: eight hex digits of an HRESULT, or a word), or
## `page_timeout` when the view was built and its page did not load in time.
## Said each time the dock says so, a Try again that fails included.
signal chat_failed(code: String)

## A WebView2 process behind the chat failed (the WebView extension's
## `webview_process_failed`): its process-failed kind, reason and exit code,
## each -1 when the runtime gave none. Said for each failure, before the
## extension brings the chat back.
signal webview_process_failed(kind: int, reason: int, exit_code: int)

## The page asked for one of the editor's main screens, by the name on its
## tab (`{"showScreen":{"name"}}`).
signal screen_asked(name: String)

## The page says what a start the app is making waits on
## (`{"gameStarting":{"line"}}`), and `""` once it is not starting.
signal game_starting_said(line: String)

## The chat's page first finished loading, `ms` after the dock was set up:
## finding Flockbay at the page's address, the WebView2 start and the page's
## load, the dock's share of an editor open. Said once per dock.
signal page_loaded(ms: int)

## The chat's page was first put on screen (`show_page`), `ms` after the dock
## was set up. Said once per dock.
signal page_on_screen(ms: int)

## The page handed the keyboard back to the editor (`{"focusEditor":true}`,
## editorCommands.ts `handKeyboardToEditor`: Esc in an empty composer).
signal editor_keyboard_asked

const FbPageDialogs := preload("page_dialogs.gd")
const FbChatAsks := preload("chat_asks.gd")
const FB_TEXT := preload("text.gd")
const WEBVIEW_CLASS := &"WebView"
const BRIDGE_SCRIPT := "bridge/flockbay-bridge.js"
## The dock's least width until a view says another (hosted_view.gd
## `chat_width`).
const LEAST_WIDTH := 440.0
const FbHostState := preload("host_state.gd")
const FbHostLook := preload("host_look.gd")
## The longest the chat's page has to load once the view is built, on a
## computer that opened the editor in `USUAL_START_MSEC`. A view that fails to
## build says so (`webview_failed`); one that builds and never loads the page
## says nothing, and the dock would read "Opening the chat…" for good. A page
## that loads after this is still shown.
const PAGE_LIMIT_MSEC := 60000
## The longest building the view waits on WebView2 at a usual start: the
## WebView extension's own default (`build_limit_sec`).
const BUILD_LIMIT_SEC := 45.0
## How long a computer the dock's waits were set for takes from the editor's
## start to the dock's first build. A slower one gets waits as many times
## longer, up to `MOST_WAIT_SCALE`.
const USUAL_START_MSEC := 20000
const MOST_WAIT_SCALE := 4.0
## A chat that could not start in time is tried again behind the panel this
## long after, the wait doubling with each try up to `RETRY_MOST_MSEC`.
const RETRY_FIRST_MSEC := 30000
const RETRY_MOST_MSEC := 300000
## The header Flockbay's bridge puts on every answer, a refusal included
## (server.rs `IDENTITY_HEADER`), and its value. The port the editor was handed
## can be another program's: one that answers a page request with its own page
## ("426 Upgrade Required" from a WebSocket server) is never shown as the chat.
const BRIDGE_HEADER := "x-flockbay-bridge"
const BRIDGE_HEADER_VALUE := "1"
## The longest one look at the page's address may take, in seconds.
const PROBE_LIMIT_SEC := 3.0
## How often the page's address is looked at again while Flockbay is not there.
const PROBE_AGAIN_MSEC := 3000

## The WebView once it is built (in the tree), else null.
var webview: Control = null
## The WebView as `setup` made it; null when the extension did not load.
var _view: Control = null
## The page's address, on the Flockbay app's bridge.
var _page_url := ""
## Looks at the page's address before the view loads it, and after every
## load, for the bridge's header.
var _probe: HTTPRequest = null
var _probing := false
## When the next look may be made.
var _probe_at_msec := 0
## The view is to be built, or built again, once a look finds Flockbay.
var _build_due := false
## A page finished loading and counts as the chat's once a look finds
## Flockbay: a reload while another program holds the port loads its answer.
var _load_unchecked := false
## The last look did not find Flockbay at the page's address.
var _unreachable := false
## What the last look found there, for Copy details.
var _unreachable_details := ""

## Shown in the chat's place until its page is on screen: the opening, then
## the failure when it could not start (host_state.gd).
var _state: FbHostState = null
## Why the chat could not start (see `chat_failed`); empty while it can.
var _failure := ""
## The plugin asked for the page to be on screen (`show_page`).
var _page_wanted := false
## The view's page finished a load since it was last built.
var _page_loaded := false
## When `PAGE_LIMIT_MSEC` started counting: the first frame after the view
## was built, or a Try again. 0 until then.
var _asked_at_msec := 0
## When the dock built its view, for `page_loaded`; -1 once that was said.
var _built_at_msec := -1
## When the dock built its view, for `page_on_screen`; -1 once that was said.
var _built_for_screen_msec := -1
## The view has been built once more with WebView2's GPU off, after its first
## build never answered (`_on_webview_failed`).
var _gpu_off := false
## How many times longer than usual this computer's waits are: the editor's
## start to the dock's first build over `USUAL_START_MSEC`, from 1 to
## `MOST_WAIT_SCALE`. 0 until that first build.
var _wait_scale := 0.0
## When the chat is next tried again behind the panel, after it did not start
## in time; 0 when no try is due.
var _retry_at_msec := 0
## Tries behind the panel since the chat last came up.
var _retries := 0
## A try behind the panel is under way: the failure stays up until the page
## loads, and a try that fails the same way is not said again.
var _quiet := false
## The failure on the panel when the try behind it began.
var _failure_before_quiet := ""

## Whether the keyboard was last in the page rather than in one of the
## editor's own windows. Windows activates the editor's own window when the
## creator comes back to it, and Godot then gives that window the keyboard
## (`_process_activate_event` in display_server_windows.cpp), so what they
## typed next reached the editor instead of the chat: W, E and R switch the
## 3D view's gizmo, and Delete removes the selected node. The same happens
## while they type in the chat, when the editor puts one of its own windows in
## front by itself (a dialog it opens and the plugin closes, its window
## reactivated when the chat's is hidden for a frame).
##
## On Windows the chat is a window of its own, so typing in it is the editor
## not being the application in front. The chat's window in front sets this,
## one of the editor's windows in front clears it, and with another
## application in front it keeps what the creator left from. Read every frame
## rather than when the front changes, so the answer never depends on whether
## Windows takes the keyboard away before or after saying so.
var _page_had_keyboard := false
var _editor_in_front := true
## The editor came back to the front and the page is to get the keyboard back
## on the next frame. A mouse press in the editor before then is the creator
## choosing where to work, and cancels it, and so does a give-back that could
## not happen within KEYBOARD_DUE_MSEC: the keyboard is then where the creator
## put it since.
var _keyboard_due := false
var _keyboard_due_until_msec := 0
const KEYBOARD_DUE_MSEC := 1500

## The chat is in Flockbay's window rather than in this dock (the app's
## `chatHost`). While it is, what the editor says to the chat goes to the app
## (`send_while_away`), which says it on the window's page, and this dock's
## page, which only says where the chat is, never gets the keyboard from the
## editor.
var _away := false
## Sends the app what this dock would post into its page while the chat is in
## Flockbay's window: `(message: String, front: bool) -> bool`, the JSON text,
## and whether the window comes forward for it. Set by the plugin.
var send_while_away := Callable()
## What Flockbay's window says to the editor and is the dock's page's alone:
## its file dialogs, the keyboard's return to it and its zoom. The window has
## its own.
const DOCK_PAGE_ONLY := ["dialog", "keyboardLost", "zoom"]


func setup(port: String, token: String, chat_id: String, data_directory: String, debug_port: String) -> void:
	title = "Flockbay"
	closable = false
	global = false
	available_layouts = EditorDock.DOCK_LAYOUT_VERTICAL
	# EditorDock.default_slot is typed EditorDock.DockSlot in Godot 4.7.
	# EditorPlugin.DOCK_SLOT_LEFT_UL is the same slot (0) in the other enum.
	default_slot = EditorDock.DOCK_SLOT_LEFT_UL
	set_least_width(LEAST_WIDTH)

	if not ClassDB.class_exists(WEBVIEW_CLASS):
		# The log keeps the plain fact, for a bug report; the dock says it in words.
		print("flockbay_editor: WebView extension missing")
		var label := Label.new()
		label.text = FB_TEXT.CHAT_MISSING_PART
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(label)
		return

	var view := ClassDB.instantiate(WEBVIEW_CLASS) as Control
	view.name = "FlockbayChat"
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Set before the WebView enters the tree: it builds the view in _ready.
	_page_url = "http://127.0.0.1:%s/" % port
	view.set(&"url", _page_url)
	if data_directory != "":
		view.set(&"data_directory", data_directory)
	else:
		print("flockbay_editor: FLOCKBAY_WEBVIEW_DATA_DIR is empty; the WebView keeps its own default folder")
	view.set(&"forward_input_events", false)
	view.set(&"devtools", debug_port != "")
	if debug_port != "":
		view.set(&"additional_browser_args", "--remote-debugging-port=%s --force-renderer-accessibility" % debug_port)
	else:
		view.set(&"additional_browser_args", "")
	var bridge_path: String = (get_script() as Script).resource_path.get_base_dir().path_join(BRIDGE_SCRIPT)
	var bridge := FileAccess.get_file_as_string(bridge_path)
	if bridge == "":
		print("flockbay_editor: the bridge script at %s is missing or empty (%s)" % [bridge_path, error_string(FileAccess.get_open_error())])
	var bridge_config := JSON.stringify({
		"port": int(port),
		"token": token,
		"chatId": chat_id,
		"debug": debug_port != "",
	})
	view.set(&"initialization_scripts", PackedStringArray([
		"window.__FLOCKBAY_BRIDGE__=" + bridge_config + ";",
		# The editor's look before the page's first paint (hostTheme.ts).
		FbHostLook.init_script(),
		bridge,
	]))
	_zoom_step = float(EditorInterface.get_editor_settings().get_project_metadata(ZOOM_SECTION, ZOOM_KEY, 1.0))
	EditorInterface.get_editor_settings().settings_changed.connect(_send_host_look)
	# Loaded once built and shown by `show_page`: the page comes up while the
	# world mounts, and is on screen only once the editor can pass it input.
	view.visible = false
	view.connect(&"ipc_message", _on_ipc_message)
	view.connect(&"webview_recovered", _on_webview_recovered)
	# A library built before the view said which process failed has no such
	# signal.
	if view.has_signal(&"webview_process_failed"):
		view.connect(&"webview_process_failed", webview_process_failed.emit)
	view.connect(&"page_load_finished", _on_page_load_finished)
	# A library built before the view could say it failed has no such signal;
	# the page's time limit still covers it.
	if view.has_signal(&"webview_failed"):
		view.connect(&"webview_failed", _on_webview_failed)
	# A library built before the view kept to its page has no such signal.
	if view.has_signal(&"navigation_refused"):
		view.connect(&"navigation_refused", _on_navigation_refused)
	if view.has_signal(&"files_dragged"):
		view.connect(&"files_dragged", _on_files_dragged)
	_view = view
	_state = FbHostState.new()
	_state.setup(FB_TEXT.PAGE_CHAT)
	_state.retry_pressed.connect(_try_again)
	add_child(_state)
	_state.show_opening(Time.get_ticks_msec())
	_probe = HTTPRequest.new()
	_probe.name = "FlockbayChatProbe"
	_probe.timeout = PROBE_LIMIT_SEC
	_probe.request_completed.connect(_on_probe_completed)
	add_child(_probe)
	# The view is built on the dock's first frame that finds Flockbay at the
	# page's address; the page's time limit starts once it is.
	_built_at_msec = Time.get_ticks_msec()
	_built_for_screen_msec = _built_at_msec
	_build_due = true


## Shows what the dock's state calls for: the chat once it is wanted and its
## page has loaded; else the panel, with the failure `_fail` put on it, or the
## opening. The native view is hidden whenever the failure is up, or it would
## cover it.
func _show_state() -> void:
	var failed := _failure != "" or _quiet
	if _state != null:
		if _unreachable:
			if not _state.is_unreachable():
				_state.show_unreachable(_unreachable_details)
		elif not failed:
			if _page_wanted and _page_loaded:
				_state.hide_state()
			elif not _state.is_opening():
				_state.show_opening(Time.get_ticks_msec())
	if webview != null:
		webview.visible = _page_wanted and not failed and not _unreachable and not _build_due


func _on_webview_failed(reason: String) -> void:
	# A first build that never answered is built once more with WebView2's GPU
	# off: on an old or driverless GPU its GPU process can hang, and the view
	# then never comes up. In a folder of its own, since WebView2 refuses a
	# second environment on one folder with other options.
	if reason == "timeout" and not _gpu_off and webview != null:
		_gpu_off = true
		print("flockbay_editor: the chat's view did not answer in time; building it once more with WebView2's GPU off")
		var args := str(webview.get(&"additional_browser_args"))
		webview.set(&"additional_browser_args", (args + " --disable-gpu").strip_edges())
		var folder := str(webview.get(&"data_directory"))
		var gpu_off_folder := "user://webview-gpu-off" if folder in ["", "user://"] else folder.trim_suffix("/") + "-gpu-off"
		webview.set(&"data_directory", gpu_off_folder)
		_try_again()
		return
	_fail(reason)


## The chat could not start. `page_timeout` is the Flockbay app not answering
## the page, which is said as that; `timeout` is WebView2 not building the view
## in time; anything else is WebView2's own failure. Either timeout is tried
## again behind the panel, and a try that fails the same way says nothing new.
func _fail(code: String) -> void:
	var said_already := _quiet and code == _failure_before_quiet
	_quiet = false
	_failure = code
	var retrying := code == "page_timeout" or code == "timeout"
	if code == "page_timeout":
		_state.show_not_answering(int(_page_limit_msec() / 1000.0), true)
	elif code == "timeout":
		_state.show_slow(int(_build_limit_sec()))
	else:
		_state.show_webview_failed(code)
	_retry_at_msec = Time.get_ticks_msec() + _retry_after_msec() if retrying else 0
	_show_state()
	if said_already:
		print("flockbay_editor: the chat did not start behind the panel either (%s); trying again in %d s" % [code, int(_retry_after_msec() / 1000.0)])
		return
	print("flockbay_editor: the chat could not start (%s)" % code)
	chat_failed.emit(code)


## `PAGE_LIMIT_MSEC` for this computer.
func _page_limit_msec() -> int:
	return int(PAGE_LIMIT_MSEC * maxf(_wait_scale, 1.0))


## `BUILD_LIMIT_SEC` for this computer.
func _build_limit_sec() -> float:
	return BUILD_LIMIT_SEC * maxf(_wait_scale, 1.0)


## How long after a timeout the next try behind the panel starts.
func _retry_after_msec() -> int:
	return mini(RETRY_FIRST_MSEC * int(pow(2.0, mini(_retries, 4))), RETRY_MOST_MSEC)


## Tries the chat again behind the failure on the panel: the view is built
## again once Flockbay answers at its address, and the panel gives way only
## when the page loads.
func _try_behind_the_panel() -> void:
	if _failure == "" or _unreachable:
		return
	_retries += 1
	print("flockbay_editor: trying the chat again behind the panel (try %d)" % _retries)
	_failure_before_quiet = _failure
	_quiet = true
	_build_due = true
	_load_unchecked = false
	_probe_at_msec = 0


## A load counts as the chat's once a look finds Flockbay at its address.
func _on_page_load_finished(_url: String) -> void:
	_load_unchecked = true
	_probe_at_msec = 0


## The view's page has loaded and Flockbay is at its address.
func _page_did_load() -> void:
	_page_loaded = true
	if _built_at_msec >= 0:
		page_loaded.emit(Time.get_ticks_msec() - _built_at_msec)
		_built_at_msec = -1
	# A page that loads after the time limit, or on a try behind the panel, is
	# a chat that works after all.
	if _retries > 0:
		print("flockbay_editor: the chat opened on try %d behind the panel" % _retries)
	_failure = ""
	_quiet = false
	_retries = 0
	_retry_at_msec = 0
	_show_state()
	# A page loaded again (a reload, a rebuilt view) gets the look as it is now,
	# and, while it holds the chat, what is selected in the editor and the
	# screen in front.
	_send_host_look()
	if _away:
		return
	_post_editor_state()


## Builds the view again once a look finds Flockbay at the page's address; a
## build that fails puts the failure back up (`webview_failed`). While Flockbay
## is not there, it looks again now.
func _try_again() -> void:
	_build_due = true
	_load_unchecked = false
	_probe_at_msec = 0
	_quiet = false
	_retry_at_msec = 0
	if _unreachable:
		return
	_failure = ""
	_page_loaded = false
	_state.show_opening(Time.get_ticks_msec())
	_show_state()


## Builds the view, or builds it again, for a page whose address Flockbay
## answers at.
func _build_view() -> void:
	if _wait_scale == 0.0:
		var started_msec := Time.get_ticks_msec()
		_wait_scale = clampf(started_msec / float(USUAL_START_MSEC), 1.0, MOST_WAIT_SCALE)
		if _wait_scale > 1.0:
			print("flockbay_editor: the editor took %d s to open; the chat waits %.1f times as long" % [int(started_msec / 1000.0), _wait_scale])
	# Before the view enters the tree, where it is built. A WebView extension
	# from before the property ignores it and waits its own 45 s.
	_view.set(&"build_limit_sec", _build_limit_sec())
	_build_due = false
	_failure = ""
	_page_loaded = false
	_load_unchecked = false
	# The page's time limit starts on the next frame.
	_asked_at_msec = 0
	if not _quiet and not _state.is_opening():
		_state.show_opening(Time.get_ticks_msec())
	if webview == null:
		webview = _view
		add_child(webview)
	else:
		webview.call(&"create_webview")
	_show_state()


## Looks at the page's address when a build or a load waits on it, at most
## one look at a time.
func _look_at_the_address() -> void:
	if _probe == null or _probing or not (_build_due or _load_unchecked):
		return
	if Time.get_ticks_msec() < _probe_at_msec:
		return
	_probing = true
	var error := _probe.request(_page_url)
	if error != OK:
		_probing = false
		_on_address_answered(false, "the request could not start: %s" % error_string(error))


func _on_probe_completed(result: int, response_code: int, headers: PackedStringArray, _body: PackedByteArray) -> void:
	_probing = false
	var ours := result == HTTPRequest.RESULT_SUCCESS and is_flockbay(headers)
	_on_address_answered(ours, "result %d, HTTP %d" % [result, response_code])


## Whether response headers (`Name: value` lines) are Flockbay's bridge's.
static func is_flockbay(headers: PackedStringArray) -> bool:
	for line in headers:
		var colon := line.find(":")
		if colon <= 0:
			continue
		if line.left(colon).strip_edges().to_lower() == BRIDGE_HEADER \
				and line.substr(colon + 1).strip_edges() == BRIDGE_HEADER_VALUE:
			return true
	return false


## A look found Flockbay at the page's address (`ours`), or found nothing
## there or another program (`how` says which). Flockbay there builds the view
## or takes the load; anything else hides the view, puts up the unreachable
## panel and looks again every `PROBE_AGAIN_MSEC`, until Flockbay answers and
## the view is built again.
func _on_address_answered(ours: bool, how: String) -> void:
	if ours:
		if _unreachable:
			print("flockbay_editor: Flockbay answers at the chat's address again; opening the chat")
			_unreachable = false
			_state.show_opening(Time.get_ticks_msec())
		if _build_due:
			_build_view()
		elif _load_unchecked:
			_load_unchecked = false
			_page_did_load()
		return
	if not _unreachable:
		print("flockbay_editor: Flockbay is not at the chat's address (%s); looking again every %d s" % [how, int(PROBE_AGAIN_MSEC / 1000.0)])
	_unreachable = true
	_unreachable_details = "The Flockbay app's bridge did not answer at the editor's address (%s)." % how
	_build_due = true
	_load_unchecked = false
	_page_loaded = false
	_failure = ""
	# The look again every few seconds is the try now.
	_quiet = false
	_retry_at_msec = 0
	_probe_at_msec = Time.get_ticks_msec() + PROBE_AGAIN_MSEC
	_show_state()


func _open_page(url: String) -> void:
	var error := OS.shell_open(url)
	if error != OK:
		print("flockbay_editor: could not open %s (%s)" % [url, error_string(error)])


## Whether the dock is one like any of Godot's (hosted_view.gd
## `chat_docks_like_any`): the developer can close it, float it and find it
## in Editor > Editor Docks. Otherwise it is neither closable nor floatable
## and is listed nowhere, the editor's left column.
func set_free(free: bool) -> void:
	closable = free
	global = free
	available_layouts = (EditorDock.DOCK_LAYOUT_VERTICAL | EditorDock.DOCK_LAYOUT_FLOATING) if free else EditorDock.DOCK_LAYOUT_VERTICAL


## Whether the chat is in Flockbay's window rather than in this dock.
func is_away() -> bool:
	return _away


## Gives the page the keyboard once the dock is on screen: a dock just opened
## or brought to the front shows a frame or two later. Given up after
## KEYBOARD_DUE_MSEC, or on a mouse press in the editor before then, as a
## give-back on the editor's return is.
func focus_chat_when_shown() -> void:
	if webview != null and webview.is_visible_in_tree():
		focus_chat()
		return
	_keyboard_due = true
	_keyboard_due_until_msec = Time.get_ticks_msec() + KEYBOARD_DUE_MSEC


## The least width the dock takes, in pixels at 100 %. The editor's Controls
## are in physical pixels and its own widgets are scaled by the editor scale;
## the page is laid out in CSS pixels at the display's scale.
func set_least_width(width: float) -> void:
	custom_minimum_size = Vector2(width, 0) * EditorInterface.get_editor_scale()


## Whether the page has been put on screen (or the WebView extension is
## missing, and there is no page to show). The dock shows the failure in its
## place while the chat could not start.
func page_shown() -> bool:
	return _view == null or _page_wanted


## Whether the view's page has finished a load since it was last built.
func page_is_loaded() -> bool:
	return _page_loaded


## Puts the page on screen, when the plugin says (plugin.gd
## `_show_the_chat_when_it_can_take_input`).
func show_page() -> void:
	if page_shown():
		return
	_page_wanted = true
	_show_state()
	if _built_for_screen_msec >= 0:
		page_on_screen.emit(Time.get_ticks_msec() - _built_for_screen_msec)
		_built_for_screen_msec = -1


## Gives the keyboard to the page (the app's `focusChat`, Focus Chat), while it
## holds the chat.
func focus_chat() -> void:
	if webview != null and not _away:
		webview.call(&"focus")


## Puts the chat in Flockbay's window (`away`) or back in this dock, as the
## app says (`chatHost`). The page the chat is on then hears what is selected
## in the editor, the screen in front and whether the game is stale, as a page
## that loads does. The keyboard's return to this page starts afresh.
func set_away(away: bool) -> void:
	if away == _away:
		return
	_away = away
	_page_had_keyboard = false
	_keyboard_due = false
	_post_editor_state()


## Says to the page that holds the chat what a page hears as it loads: what is
## selected in the editor, the screen in front and whether the game is stale.
func _post_editor_state() -> void:
	post_selection(_selection)
	if _screen != "":
		post_screen(_screen)
	post_game_stale(_game_stale)


## Says `message` (a JSON text) to the page that holds the chat: this dock's,
## or, while the chat is in Flockbay's window, the window's through the app,
## which brings the window forward when `front`. False when nothing could
## hear it.
func _post(message: String, front := false) -> bool:
	if _away:
		return send_while_away.is_valid() and bool(send_while_away.call(message, front))
	if webview == null or not _page_loaded or _failure != "":
		return false
	webview.call(&"post_message", message)
	return true


## Sends the page one of the editor's commands, by its editorCommands.ts name
## (`focusComposer`, `newChat`, …); the bridge says it on the page's window.
## `front` is a command whose next step is in the chat: while the chat is in
## Flockbay's window, that window comes forward for it. False when there is no
## loaded page to hear it.
func post_command(command_name: String, front := false) -> bool:
	return _post(JSON.stringify({"editorCommand": {"name": command_name}}), front)


## What is selected in the editor (editor_selection.gd), said to the page as
## `editorSelection`, null when nothing is; said again when the page loads.
var _selection: Variant = null


## The editor's screen in front (2D, 3D, Script, Game), said to the page
## as `editorScreen`; said again when the page loads.
var _screen := ""


func post_screen(screen_name: String) -> void:
	_screen = screen_name
	_post(JSON.stringify({"editorScreen": screen_name}))


## Whether the running game is older than the scene, said to the page as
## `gameStale` (the band's Restart stands out only then); said again when the
## page loads.
var _game_stale := false


func post_game_stale(stale: bool) -> void:
	_game_stale = stale
	_post(JSON.stringify({"gameStale": stale}))


func post_selection(selection: Variant) -> void:
	_selection = selection
	_post(JSON.stringify({"editorSelection": selection}))


## The keyboard went back to the editor on the page's own ask: it is not given
## back to the page when the editor next comes to the front.
func release_keyboard() -> void:
	_page_had_keyboard = false
	_keyboard_due = false


## Whether the keyboard is in the page now. Always false where the extension
## cannot tell (it answers on Windows only).
func page_has_keyboard() -> bool:
	return webview != null and bool(webview.call(&"page_has_focus"))


func _process(_delta: float) -> void:
	if _retry_at_msec > 0 and Time.get_ticks_msec() >= _retry_at_msec:
		_retry_at_msec = 0
		_try_behind_the_panel()
	_look_at_the_address()
	# The time limit is the view's load: not a view waiting for Flockbay at its
	# address, nor a load being looked at.
	if webview != null and _failure == "" and not _page_loaded and not _build_due and not _load_unchecked:
		var now := Time.get_ticks_msec()
		if _asked_at_msec == 0:
			_asked_at_msec = now
		elif now - _asked_at_msec >= _page_limit_msec():
			_fail("page_timeout")
	if _keyboard_due:
		# Frames run after the pass over the window's messages, so Godot's own
		# SetFocus for this activation is done. Only into a window that is
		# active: moving the keyboard into an inactive window activates it, and
		# Godot then takes the editor for the application in front. Only into a
		# chat on screen: one hidden for a frame waits until it shows again.
		if get_window().has_focus() and webview != null and webview.is_visible_in_tree():
			_keyboard_due = false
			focus_chat()
		elif Time.get_ticks_msec() > _keyboard_due_until_msec:
			_keyboard_due = false
		return
	# The page holds no chat to type in while the chat is in Flockbay's window.
	if _away:
		return
	if page_has_keyboard():
		_page_had_keyboard = true
	elif _editor_in_front:
		_page_had_keyboard = false


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_editor_in_front = false
			_keyboard_due = false
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_editor_in_front = true
			_keyboard_due = _page_had_keyboard and not _away
			_keyboard_due_until_msec = Time.get_ticks_msec() + KEYBOARD_DUE_MSEC
		NOTIFICATION_THEME_CHANGED:
			# The editor rebuilt its theme (a preset, a colour, the contrast).
			if webview != null:
				_send_host_look.call_deferred()


func _input(event: InputEvent) -> void:
	if _keyboard_due and event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		_keyboard_due = false


## The view's WebView2 process failed and the extension brought the chat back
## (or could not): one line in the editor's log, which the app keeps.
func _on_webview_recovered(how: String) -> void:
	print("flockbay_editor: the chat's WebView2 process failed; the chat %s" % how)


## What Flockbay's window says to the editor while the chat is in it (the
## app's `send_to_editor`), as this dock's page says it over the WebView's
## IPC, and answered the same way. What is the dock page's alone
## (`DOCK_PAGE_ONLY`) is not taken from the window.
func take_window_message(message: String) -> void:
	var parsed: Variant = JSON.parse_string(message)
	if not (parsed is Dictionary):
		return
	for dock_only: String in DOCK_PAGE_ONLY:
		if (parsed as Dictionary).has(dock_only):
			print("flockbay_editor: Flockbay's window sent %s, which only the dock's page sends" % dock_only)
			return
	_on_page_message(parsed)


func _on_ipc_message(message: String) -> void:
	var parsed: Variant = JSON.parse_string(message)
	if not (parsed is Dictionary):
		return
	_on_page_message(parsed)


func _on_page_message(parsed: Dictionary) -> void:
	var dialog: Variant = (parsed as Dictionary).get("dialog")
	if dialog is Dictionary:
		FbPageDialogs.show(webview, dialog)
		return
	var screen: Variant = (parsed as Dictionary).get("showScreen")
	if screen is Dictionary and (screen as Dictionary).get("name") is String:
		screen_asked.emit((screen as Dictionary)["name"])
		return
	var starting: Variant = (parsed as Dictionary).get("gameStarting")
	if starting is Dictionary:
		var line: Variant = (starting as Dictionary).get("line")
		game_starting_said.emit(line if line is String else "")
		return
	# Flockbay's window took the chat (a move, or its page loaded again while
	# holding it) and asks for what a loading page hears.
	var state_asked: Variant = (parsed as Dictionary).get("editorStateAsked")
	if state_asked is bool and state_asked:
		_post_editor_state()
		return
	var focus_editor: Variant = (parsed as Dictionary).get("focusEditor")
	if focus_editor is bool and focus_editor:
		editor_keyboard_asked.emit()
		return
	# The page lost the keyboard while the creator was typing in it, with no
	# press in the page to explain it. With the chat's window still in front
	# nothing else has it: the keyboard goes back into the page, to the field
	# it left. Anything else in front is left alone, and so is a page whose
	# chat is in Flockbay's window.
	var keyboard_lost: Variant = (parsed as Dictionary).get("keyboardLost")
	if keyboard_lost is bool and keyboard_lost:
		if page_has_keyboard() and not _away:
			focus_chat()
		return
	var editor_key: Variant = (parsed as Dictionary).get("editorKey")
	if editor_key is Dictionary:
		_press_editor_key(editor_key)
		return
	var open_in_editor: Variant = (parsed as Dictionary).get("openInEditor")
	if open_in_editor is Dictionary:
		FbChatAsks.open_in_editor(open_in_editor)
		return
	var zoom: Variant = (parsed as Dictionary).get("zoom")
	if zoom is String:
		_step_zoom(zoom)


## A res:// path the editor names (the Game screen's Output), opened where the
## chat opens its own: the page decides, in the developer's code editor when
## one is in effect (editorCommands.ts `openInEditor`), else here. With no page
## to ask, here.
func open_path(path: String, line: int) -> void:
	var ask := {"path": path}
	if line > 0:
		ask["line"] = line
	if not _post(JSON.stringify({"openPath": ask})):
		FbChatAsks.open_in_editor(ask)


## The dock's own zoom step, kept per project in the editor's project metadata.
const ZOOM_SECTION := "flockbay"
const ZOOM_KEY := "chat_zoom"
const ZOOM_STEPS := [0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]

## Ctrl+= / Ctrl+- / Ctrl+0 in the chat, on top of the editor's scale.
var _zoom_step := 1.0


## The page's zoom: the editor's (host_look.gd) times the dock's own step.
func _page_zoom() -> float:
	return FbHostLook.zoom(get_window() if is_inside_tree() else null, _zoom_step)


## Hands the page the editor's look and zoom as they are now.
func _send_host_look() -> void:
	if webview == null:
		return
	webview.call(&"post_message", FbHostLook.message())
	webview.call(&"zoom", _page_zoom())


func _step_zoom(direction: String) -> void:
	var at := ZOOM_STEPS.find(_zoom_step)
	if at < 0:
		at = ZOOM_STEPS.find(1.0)
	match direction:
		"in":
			at = mini(at + 1, ZOOM_STEPS.size() - 1)
		"out":
			at = maxi(at - 1, 0)
		"reset":
			at = ZOOM_STEPS.find(1.0)
		_:
			return
	_zoom_step = ZOOM_STEPS[at]
	EditorInterface.get_editor_settings().set_project_metadata(ZOOM_SECTION, ZOOM_KEY, _zoom_step)
	if webview != null:
		webview.call(&"zoom", _page_zoom())


## A key the page hands the editor while the chat has the keyboard
## (chat_asks.gd `EDITOR_KEYS`).
func _press_editor_key(key: Dictionary) -> void:
	if FbChatAsks.types_in_the_editor(key):
		editor_keyboard_asked.emit()
	FbChatAsks.press_editor_key(key)


## Files dragged over or dropped on the chat. The page hears them as the
## drag-and-drop events Tauri raises in the app's window (the bridge raises
## them), so a dropped file attaches in the dock as it does there.
func _on_files_dragged(kind: String, paths: PackedStringArray, position: Vector2) -> void:
	var drag := {"type": kind, "paths": Array(paths), "position": {"x": position.x, "y": position.y}}
	webview.call(&"post_message", JSON.stringify({"dragDrop": drag}))


## A link or a script tried to take the chat to another page, or to open a
## window, and the chat stayed where it was. A web address opens in the
## system's browser; anything else is only noted.
func _on_navigation_refused(url: String) -> void:
	if url.begins_with("https://") or url.begins_with("http://") or url.begins_with("mailto:"):
		_open_page(url)
	else:
		print("flockbay_editor: the chat stayed on its page instead of opening %s" % url)
