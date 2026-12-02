@tool
extends RefCounted
## The editor's look, handed to every page of the app the editor hosts (the
## chat dock) so each reads as part of the editor: the editor
## theme's colours by Godot's names, dark or light, the corner radius, and the
## script editor's highlighting colours, which hostTheme.ts maps onto the
## app's palette and its code colours; and the page's zoom, which follows the
## editor's scale and main font size.
##
## A page gets the look before its first paint (`init_script`), again when it
## loads, and whenever the editor's theme or settings change.

const COLORS := [
	"base_color", "accent_color", "dark_color_1", "dark_color_2", "dark_color_3",
	"contrast_color_1", "contrast_color_2", "font_color", "font_disabled_color",
	"mono_color", "success_color", "warning_color", "error_color",
]
## The script editor's colours code in the chat is drawn in, by their names
## under text_editor/theme/highlighting/ in the Editor Settings.
const CODE_COLORS := [
	"background_color", "text_color", "symbol_color", "keyword_color",
	"control_flow_keyword_color", "base_type_color", "engine_type_color",
	"string_color", "number_color", "comment_color", "function_color",
	"member_variable_color", "gdscript/function_definition_color",
	"gdscript/annotation_color",
]
## Godot's own default main font size, which a page at zoom 1 matches.
const DEFAULT_MAIN_FONT_SIZE := 14.0


## The editor's look as the page reads it: `{dark, colors, cornerRadius, code}`.
static func theme() -> Dictionary:
	var editor_theme := EditorInterface.get_editor_theme()
	var colors := {}
	for color_name: String in COLORS:
		if editor_theme.has_color(color_name, &"Editor"):
			colors[color_name] = "#" + editor_theme.get_color(color_name, &"Editor").to_html(false)
	var base := editor_theme.get_color(&"base_color", &"Editor")
	var dark := base.get_luminance() < 0.5
	if editor_theme.has_constant(&"dark_theme", &"Editor"):
		dark = editor_theme.get_constant(&"dark_theme", &"Editor") != 0
	var settings := EditorInterface.get_editor_settings()
	var radius: Variant = null
	if settings.has_setting("interface/theme/corner_radius"):
		radius = int(settings.get_setting("interface/theme/corner_radius"))
	var code := {}
	for setting: String in CODE_COLORS:
		var key := "text_editor/theme/highlighting/" + setting
		if settings.has_setting(key):
			var value: Variant = settings.get_setting(key)
			if value is Color:
				code[setting] = "#" + (value as Color).to_html(true)
	return {"dark": dark, "colors": colors, "cornerRadius": radius, "code": code}


## The initialization script that sets the look before the page's first paint.
static func init_script() -> String:
	return "window.__FLOCKBAY_HOST_THEME__=" + JSON.stringify(theme()) + ";"


## The `post_message` text that hands a loaded page the look as it is now.
static func message() -> String:
	return JSON.stringify({"hostTheme": theme()})


## The page's zoom in `window`. On Windows the page is already scaled by the
## display's DPI and the editor by its own scale (Editor Settings > Interface >
## Editor > Display Scale), so the page is zoomed by the one over the other;
## then by the editor's main font size over Godot's default, and by `step`, a
## page's own zoom on top.
static func zoom(window: Window, step: float = 1.0) -> float:
	var level := 1.0
	if OS.get_name() == "Windows" and window != null:
		var dpi := DisplayServer.screen_get_dpi(window.current_screen)
		if dpi > 0:
			level = EditorInterface.get_editor_scale() * 96.0 / dpi
	var settings := EditorInterface.get_editor_settings()
	if settings.has_setting("interface/editor/main_font_size"):
		var font_size := float(settings.get_setting("interface/editor/main_font_size"))
		if font_size > 0.0:
			level *= font_size / DEFAULT_MAIN_FONT_SIZE
	return clampf(level * step, 0.5, 3.0)
