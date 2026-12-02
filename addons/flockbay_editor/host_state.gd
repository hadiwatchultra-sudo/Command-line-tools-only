@tool
extends CenterContainer
## What a page of the app shows in its place while the page is not on screen:
## its WebView starting, the Flockbay app not answering, or WebView2 failing
## (a WebView2 process that dies and cannot be rebuilt is a failed build too).
## The chat dock's panel: its owner says which state; this draws it and says
## when Try again is pressed.

signal retry_pressed

const FB_TEXT := preload("text.gd")

## The elapsed time is said from this far into an opening.
const SAY_ELAPSED_AFTER_MSEC := 5000
## The editor's own spinner: its icons Progress1 to Progress8.
const SPINNER_FRAMES := 8
const SPINNER_FRAME_MSEC := 100
## ERROR_FILE_NOT_FOUND as an HRESULT: WebView2 found no runtime to start.
const RUNTIME_MISSING := "80070002"
## Microsoft's Evergreen Bootstrapper for the WebView2 Runtime.
const WEBVIEW2_INSTALLER_URL := "https://go.microsoft.com/fwlink/p/?LinkId=2124703"
## Flockbay's support, the same address the app's Help opens: it redirects to
## the Discord invite, so the invite is not compiled in here.
const SUPPORT_URL := "https://flockbay.com/discord"

## The page in words, as its opening line names it: "the chat".
var _page := FB_TEXT.PAGE_CHAT
## When the opening being shown started; -1 when no opening is shown.
var _opening_since_msec := -1
## What Copy details puts on the clipboard: the code and what it means.
var _details := ""

var _spinner: TextureRect = null
var _title: Label = null
var _detail: Label = null
var _buttons: HBoxContainer = null
var _retry: Button = null
var _install: Button = null
var _help: Button = null
var _copy: Button = null


## Builds the panel. `page` names the page in its lines ("the chat").
func setup(page: String) -> void:
	_page = page
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var editor_scale := EditorInterface.get_editor_scale()
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override(&"separation", int(10 * editor_scale))
	column.custom_minimum_size = Vector2(300, 0) * editor_scale
	_spinner = TextureRect.new()
	_spinner.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	_spinner.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(_spinner)
	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_title)
	_detail = Label.new()
	_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Secondary to the title, in the editor's own text colour.
	_detail.modulate = Color(1, 1, 1, 0.7)
	column.add_child(_detail)
	_buttons = HBoxContainer.new()
	_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	_buttons.add_theme_constant_override(&"separation", int(8 * editor_scale))
	_retry = _button(FB_TEXT.PAGE_TRY_AGAIN, "", func() -> void: retry_pressed.emit())
	_install = _button(FB_TEXT.PAGE_INSTALL_WEBVIEW2, WEBVIEW2_INSTALLER_URL, func() -> void: _open_page(WEBVIEW2_INSTALLER_URL))
	_help = _button(FB_TEXT.PAGE_GET_HELP, SUPPORT_URL, func() -> void: _open_page(SUPPORT_URL))
	_copy = _button(FB_TEXT.PAGE_COPY_DETAILS, "", _copy_details)
	column.add_child(_buttons)
	add_child(column)
	set_process(false)


func _button(text: String, tooltip: String, pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tooltip
	button.pressed.connect(pressed)
	_buttons.add_child(button)
	return button


## The page is starting: the editor's spinner and "Opening the chat…", with
## the seconds so far once it has taken `SAY_ELAPSED_AFTER_MSEC`.
func show_opening(since_msec: int) -> void:
	_opening_since_msec = since_msec
	_details = ""
	_title.text = FB_TEXT.PAGE_OPENING.format({"page": _page})
	_detail.text = ""
	_detail.visible = false
	_spinner.visible = true
	_buttons.visible = false
	visible = true
	set_process(true)
	_process(0.0)


## The page did not load in `seconds`: the WebView is up and the Flockbay app,
## which serves the page, did not answer it. `retrying` says the page's owner
## tries again in the background.
func show_not_answering(seconds: int, retrying := false) -> void:
	var detail := FB_TEXT.PAGE_NOT_ANSWERING_DETAIL.format({"page": _sentence_page(), "seconds": seconds})
	_show_failure(
		FB_TEXT.PAGE_NOT_ANSWERING,
		detail + " " + FB_TEXT.PAGE_KEEPS_TRYING if retrying else detail,
		"page_timeout: the page at the Flockbay app's address did not load in %d s." % seconds,
		false,
	)


## WebView2 did not build the view in `seconds`, the time this computer is
## given; the page's owner tries again in the background.
func show_slow(seconds: int) -> void:
	_show_failure(
		FB_TEXT.PAGE_SLOW.format({"page": _sentence_page()}),
		FB_TEXT.PAGE_SLOW_DETAIL.format({"seconds": seconds}),
		"timeout: WebView2 did not answer within %d s." % seconds,
		false,
	)


## The Flockbay app is not at the address the editor was handed: nothing
## answers there, or another program does. `details` is what Copy details
## puts on the clipboard. The page's owner keeps asking and leaves this panel
## once the app answers.
func show_unreachable(details: String) -> void:
	_show_failure(
		FB_TEXT.PAGE_UNREACHABLE,
		FB_TEXT.PAGE_UNREACHABLE_DETAIL.format({"page": _page}),
		details,
		false,
	)


## Whether the unreachable panel is what the panel shows now.
func is_unreachable() -> bool:
	return visible and _title.text == FB_TEXT.PAGE_UNREACHABLE


## WebView2 could not build the view: `code` is the WebView extension's
## reason (eight hex digits of an HRESULT, or one word).
func show_webview_failed(code: String) -> void:
	var hresult := code.length() == 8 and code.is_valid_hex_number()
	var details := "WebView2 error 0x%s" % code if hresult else "WebView2 error: %s" % code
	if code == RUNTIME_MISSING:
		_show_failure(
			FB_TEXT.PAGE_NO_WEBVIEW2.format({"page": _sentence_page()}),
			FB_TEXT.PAGE_NO_WEBVIEW2_DETAIL,
			details,
			true,
		)
		return
	_show_failure(
		FB_TEXT.PAGE_WEBVIEW2_FAILED.format({"page": _sentence_page()}),
		FB_TEXT.PAGE_WEBVIEW2_FAILED_DETAIL,
		details,
		false,
	)


## Whether the opening is what the panel shows now.
func is_opening() -> bool:
	return visible and _opening_since_msec >= 0


func hide_state() -> void:
	_opening_since_msec = -1
	visible = false
	set_process(false)


func _show_failure(title: String, detail: String, details: String, offer_install: bool) -> void:
	_opening_since_msec = -1
	_details = details
	_title.text = title
	_detail.text = detail
	_detail.visible = true
	_spinner.visible = false
	_retry.visible = true
	_install.visible = offer_install
	_buttons.visible = true
	visible = true
	set_process(false)


## "The chat": the page as a sentence starts it.
func _sentence_page() -> String:
	return _page.substr(0, 1).to_upper() + _page.substr(1)


func _process(_delta: float) -> void:
	if _opening_since_msec < 0:
		return
	var now := Time.get_ticks_msec()
	var frame := int(now / float(SPINNER_FRAME_MSEC)) % SPINNER_FRAMES + 1
	var editor_theme := EditorInterface.get_editor_theme()
	var icon := StringName("Progress%d" % frame)
	if editor_theme.has_icon(icon, &"EditorIcons"):
		_spinner.texture = editor_theme.get_icon(icon, &"EditorIcons")
	var elapsed := now - _opening_since_msec
	if elapsed >= SAY_ELAPSED_AFTER_MSEC:
		_detail.text = FB_TEXT.PAGE_ELAPSED.format({"seconds": floori(elapsed / 1000.0)})
		_detail.visible = true


func _copy_details() -> void:
	DisplayServer.clipboard_set(_details)


func _open_page(url: String) -> void:
	var error := OS.shell_open(url)
	if error != OK:
		print("flockbay_editor: could not open %s (%s)" % [url, error_string(error)])
