@tool
extends EditorPlugin
## A page of the app across the editor's main area: a screen beside Godot's
## own and Flockbay's Game, with the chat still open in its dock. Each screen
## is a plugin of its own in the same add-on, because an editor plugin owns at
## most one main screen and the host's (plugin.gd) is Game. A screen's plugin
## lives in its own folder one level down and says only its name, its page
## and its tab's glyph.
##
## The page is the app's bundle from the bridge server with `?screen=<id>`,
## the same bundle and bridge the chat dock loads, so it reads the same app,
## and it wears the editor's look as the dock does (host_look.gd). It is built
## the first time the screen is shown, and its native view is hidden whenever
## the screen is not. Until its page has loaded, the screen shows the same
## panel the dock does (host_state.gd): the opening, the Flockbay app not
## answering, or WebView2 failing, with Try again. It answers the page's file
## dialogs the way the dock does (page_dialogs.gd), opens a web address the
## page tries to leave for in the system's browser, and hears the app's
## messages through the host plugin (plugin.gd `app_message`).

const FbPageDialogs := preload("page_dialogs.gd")
const FbHostState := preload("host_state.gd")
const FbHostLook := preload("host_look.gd")
const FB_TEXT := preload("text.gd")
## Where the host plugin keeps itself on Engine (plugin.gd `HOST_META`).
const HOST_META := "flockbay_editor_host"

const WEBVIEW_CLASS := &"WebView"
## From a screen's own folder.
const BRIDGE_SCRIPT := "../bridge/flockbay-bridge.js"
## The size of Godot's own screen glyphs, before the editor's scale.
const ICON_SIZE := 16.0
## The longest the page has to load once its view is built, as the chat
## dock's: a view that builds and never loads says nothing on its own.
const PAGE_LIMIT_MSEC := 60000

## Fills the editor's main screen while this screen is the one shown.
var _panel: Control = null
## The page; null until the screen is first shown, or when the extension is missing.
var _webview: Control = null
## Shown in the page's place until it has loaded: the opening, then the
## failure when it could not start.
var _state: FbHostState = null
## Why the page could not start: WebView2's code, `page_timeout`, or
## `webview_missing`; empty while it can.
var _failure := ""
var _page_loaded := false
## When `PAGE_LIMIT_MSEC` started counting: the build or a Try again. 0 while
## nothing is loading.
var _asked_at_msec := 0
## What the page is told once it has loaded, oldest first (`post_when_loaded`).
var _unposted: Array[String] = []
## The host plugin, once it is there: the two load in no set order.
var _host = null


## The name on the screen's tab, and what `set_main_screen_editor` is given.
func _screen_name() -> String:
	return ""


## The page's `screen` query, as the app's bundle reads it.
func _screen_id() -> String:
	return ""


## The tab's glyph, a white-stroked SVG drawn on Godot's 16-pixel grid, from
## the screen's own folder.
func _icon_path() -> String:
	return ""


## A message from the app the host plugin does not act on itself.
func _on_app_message(_what: String, _body: Dictionary) -> void:
	pass


static func _launched_by_app() -> bool:
	return DisplayServer.get_name() != "headless" \
		and OS.get_environment("FLOCKBAY_BRIDGE_PORT") != "" \
		and OS.get_environment("FLOCKBAY_BRIDGE_TOKEN") != ""


func _has_main_screen() -> bool:
	# Asked before _enter_tree. In an editor the app did not launch there is no
	# screen at all.
	return _launched_by_app()


func _get_plugin_name() -> String:
	return _screen_name()


## The screen's glyph, drawn in the colour Godot draws its own icons in: its
## white is that colour.
func _get_plugin_icon() -> Texture2D:
	var path := (get_script() as Script).resource_path.get_base_dir().path_join(_icon_path()).simplify_path()
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		print("flockbay_editor: no tab icon at %s (%s)" % [path, error_string(FileAccess.get_open_error())])
		return null
	text = text.replace("#ffffff", "#" + _icon_ink().to_html(false))
	var image := Image.new()
	if image.load_svg_from_string(text, EditorInterface.get_editor_scale()) != OK:
		print("flockbay_editor: the tab icon at %s did not draw" % path)
		return null
	return ImageTexture.create_from_image(image)


## The colour Godot draws its icons' glyphs in now, read off the most opaque
## pixel of its Play icon, which is drawn in that colour alone (light on a
## dark theme, dark on a light one); the editor's text colour when that icon
## has no picture.
static func _icon_ink() -> Color:
	var theme := EditorInterface.get_editor_theme()
	var texture := theme.get_icon(&"Play", &"EditorIcons")
	var image := texture.get_image() if texture != null else null
	var ink := Color.TRANSPARENT
	if image != null and not image.is_empty():
		for y in image.get_height():
			for x in image.get_width():
				var pixel := image.get_pixel(x, y)
				if pixel.a > ink.a:
					ink = pixel
	if ink.a <= 0.0:
		print("flockbay_editor: Godot's Play icon has no picture to take the icon colour from; the tab icon takes the text colour")
		return theme.get_color(&"font_color", &"Editor")
	return Color(ink, 1.0)


func _enter_tree() -> void:
	if not _launched_by_app():
		set_process(false)
		return
	_panel = Control.new()
	_panel.name = "Flockbay%sScreen" % _screen_id().to_pascal_case()
	# The main screen is a VBoxContainer: the panel fills it by size flags.
	_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_state = FbHostState.new()
	_state.setup(_screen_name())
	_state.retry_pressed.connect(_try_again)
	_panel.add_child(_state)
	_state.hide_state()
	# The editor rebuilt its theme (a preset, a colour, the contrast).
	_panel.theme_changed.connect(_send_host_look)
	EditorInterface.get_editor_main_screen().add_child(_panel)
	_make_visible(false)


func _exit_tree() -> void:
	var settings := EditorInterface.get_editor_settings()
	if settings.settings_changed.is_connected(_send_host_look):
		settings.settings_changed.disconnect(_send_host_look)
	if _host != null and is_instance_valid(_host) and _host.app_message.is_connected(_on_app_message):
		_host.app_message.disconnect(_on_app_message)
	_host = null
	if _panel != null:
		_panel.queue_free()
	_panel = null
	_webview = null
	_state = null


func _make_visible(visible: bool) -> void:
	if _panel == null:
		return
	_panel.visible = visible
	if visible and _webview == null and _failure == "":
		_build_page()
	_show_page()


## Shows this screen in the editor's main area, built the first time.
func show_screen() -> void:
	EditorInterface.set_main_screen_editor(_screen_name())


## Tells the page `message` (its JSON text) once it has loaded, or now when it
## has: a page still opening hears it as it loads.
func post_when_loaded(message: String) -> void:
	if _webview != null and _page_loaded and _failure == "":
		_webview.call(&"post_message", message)
		return
	_unposted.append(message)


## The native view is on screen only while the screen is shown, its page has
## loaded and nothing has failed; it would cover the panel otherwise.
func _show_page() -> void:
	if _webview != null:
		_webview.visible = _panel != null and _panel.visible and _page_loaded and _failure == ""


## The page: the app's bundle, its bridge and the editor's chat, with the
## same WebView2 folder and browser arguments as the chat dock, which one
## browser process needs to host both.
func _build_page() -> void:
	if not ClassDB.class_exists(WEBVIEW_CLASS):
		print("flockbay_editor: WebView extension missing; %s cannot start" % _screen_name())
		_failure = "webview_missing"
		var label := Label.new()
		label.text = FB_TEXT.PAGE_MISSING_PART.format({"page": _screen_name()})
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_panel.add_child(label)
		return
	var port := OS.get_environment("FLOCKBAY_BRIDGE_PORT")
	var token := OS.get_environment("FLOCKBAY_BRIDGE_TOKEN")
	var debug_port := OS.get_environment("FLOCKBAY_EDITOR_CHAT_DEBUG_PORT")
	var data_directory := OS.get_environment("FLOCKBAY_WEBVIEW_DATA_DIR")
	_webview = ClassDB.instantiate(WEBVIEW_CLASS) as Control
	_webview.name = "%sView" % _panel.name
	_webview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_webview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_webview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Set before the WebView enters the tree: it builds the view in _ready.
	_webview.set(&"url", "http://127.0.0.1:%s/?screen=%s" % [port, _screen_id()])
	if data_directory != "":
		_webview.set(&"data_directory", data_directory)
	_webview.set(&"forward_input_events", false)
	_webview.set(&"devtools", debug_port != "")
	if debug_port != "":
		_webview.set(&"additional_browser_args", "--remote-debugging-port=%s --force-renderer-accessibility" % debug_port)
	else:
		_webview.set(&"additional_browser_args", "")
	var bridge_path: String = (get_script() as Script).resource_path.get_base_dir().path_join(BRIDGE_SCRIPT).simplify_path()
	var bridge := FileAccess.get_file_as_string(bridge_path)
	if bridge == "":
		print("flockbay_editor: the bridge script at %s is missing or empty (%s)" % [bridge_path, error_string(FileAccess.get_open_error())])
	var bridge_config := JSON.stringify({
		"port": int(port),
		"token": token,
		"chatId": OS.get_environment("FLOCKBAY_CHAT_ID"),
		"debug": debug_port != "",
	})
	_webview.set(&"initialization_scripts", PackedStringArray([
		"window.__FLOCKBAY_BRIDGE__=" + bridge_config + ";",
		# The editor's look before the page's first paint (hostTheme.ts).
		FbHostLook.init_script(),
		bridge,
	]))
	_webview.connect(&"ipc_message", _on_ipc_message)
	_webview.connect(&"page_load_finished", _on_page_load_finished)
	if _webview.has_signal(&"webview_failed"):
		_webview.connect(&"webview_failed", _on_webview_failed)
	if _webview.has_signal(&"navigation_refused"):
		_webview.connect(&"navigation_refused", _on_navigation_refused)
	var settings := EditorInterface.get_editor_settings()
	if not settings.settings_changed.is_connected(_send_host_look):
		settings.settings_changed.connect(_send_host_look)
	# Loaded hidden, and shown once its page has loaded (`_show_page`).
	_webview.visible = false
	_state.show_opening(Time.get_ticks_msec())
	_asked_at_msec = Time.get_ticks_msec()
	_panel.add_child(_webview)


## Finds the host plugin until it is there, and while the page loads: past
## `PAGE_LIMIT_MSEC` the Flockbay app, which serves it, has not answered, and
## the panel says so. A page that loads after that is shown all the same.
func _process(_delta: float) -> void:
	# An editor the app did not launch has no screen (`_enter_tree`).
	if _panel == null:
		return
	_find_host()
	if _webview == null or _page_loaded or _failure != "" or _asked_at_msec == 0:
		return
	if Time.get_ticks_msec() - _asked_at_msec >= PAGE_LIMIT_MSEC:
		_fail("page_timeout")


func _find_host() -> void:
	if _host != null and is_instance_valid(_host):
		return
	if not Engine.has_meta(HOST_META):
		return
	var found: Variant = Engine.get_meta(HOST_META)
	if found == null or not is_instance_valid(found) or not (found as Object).has_signal(&"app_message"):
		return
	_host = found
	if not _host.app_message.is_connected(_on_app_message):
		_host.app_message.connect(_on_app_message)


## Said in the editor's Output; the screen's panel says it in words.
func _fail(code: String) -> void:
	_failure = code
	if code == "page_timeout":
		_state.show_not_answering(int(PAGE_LIMIT_MSEC / 1000.0))
	else:
		_state.show_webview_failed(code)
	print("flockbay_editor: %s could not start (%s)" % [_screen_name(), code])
	_show_page()


func _on_page_load_finished(_url: String) -> void:
	_page_loaded = true
	_failure = ""
	_asked_at_msec = 0
	_state.hide_state()
	_show_page()
	# A page loaded again (a reload, a rebuilt view) gets the look as it is now.
	_send_host_look()
	var unposted := _unposted
	_unposted = []
	for message in unposted:
		_webview.call(&"post_message", message)


func _on_webview_failed(reason: String) -> void:
	_fail(reason)


## Builds the view again; a build that fails puts the failure back up
## (`webview_failed`).
func _try_again() -> void:
	if _webview == null:
		return
	_failure = ""
	_page_loaded = false
	_state.show_opening(Time.get_ticks_msec())
	_show_page()
	_webview.call(&"create_webview")
	_asked_at_msec = Time.get_ticks_msec()


## Hands the page the editor's look and zoom as they are now.
func _send_host_look() -> void:
	if _webview == null or not _page_loaded:
		return
	_webview.call(&"post_message", FbHostLook.message())
	_webview.call(&"zoom", FbHostLook.zoom(_panel.get_window() if _panel != null and _panel.is_inside_tree() else null))


## A link or a script tried to take the page to another address and the page
## stayed: a web address opens in the system's browser.
func _on_navigation_refused(url: String) -> void:
	if url.begins_with("https://") or url.begins_with("http://") or url.begins_with("mailto:"):
		var error := OS.shell_open(url)
		if error != OK:
			print("flockbay_editor: could not open %s (%s)" % [url, error_string(error)])
	else:
		print("flockbay_editor: %s stayed on its page instead of opening %s" % [_screen_name(), url])


func _on_ipc_message(message: String) -> void:
	var parsed: Variant = JSON.parse_string(message)
	if not (parsed is Dictionary):
		return
	var dialog: Variant = (parsed as Dictionary).get("dialog")
	if dialog is Dictionary:
		FbPageDialogs.show(_webview, dialog)
		return
	# A screen asked from this page (Beginner's way back to Game): the host
	# plugin shows it, as it does a screen the chat asks for.
	var screen: Variant = (parsed as Dictionary).get("showScreen")
	if screen is Dictionary and (screen as Dictionary).get("name") is String:
		_find_host()
		if _host != null and is_instance_valid(_host) and _host.has_method(&"show_screen"):
			_host.show_screen((screen as Dictionary)["name"])
		else:
			print("flockbay_editor: %s asked for a screen with no host plugin to show it" % _screen_name())
