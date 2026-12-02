@tool
extends RefCounted
## Which editor the hosted editor is: Beginner, Simple or Full.
##
## Beginner is the chat and Flockbay's own screens, Game and Publishing
## Tools, and nothing else of Godot's: every dock but the chat is closed,
## Godot's 2D and 3D screens are put away with the rest, so the game is seen
## in Game, and the editor's top row goes too. The chat's own header reaches
## what that row held: Play shows Game, Publishing Tools shows that screen
## (which leads back to Game), and Settings switches the view. It is where every project opens until the developer
## chooses another view, made here or elsewhere, and the chat says once that
## Simple and Full are one switch away.
## Simple is Godot's editor with the Asset Store, Import and History put away:
## the main menu, the Scene dock, the Node dock (Signals, Groups), the
## Inspector, FileSystem, the Script editor, the scene tabs and the bottom
## panel (Output, Debugger) stay.
## Full is Godot's editor with Flockbay added. Everything in the host plugin
## that puts part of the editor away asks the view in hand, so the two differ
## in this file and nowhere else (the switch, Settings and the app's choice
## file name them too).
##
## The choice is one line in the hosted editor's own settings folder (the one
## the app redirects, never a developer's own Godot's), so it holds for every
## game this install opens. It is read as the editor starts and can change
## while the editor is open (plugin.gd `set_view`). Until there is one, every
## project opens in Beginner.
##
## The feature names and editor classes named here are Godot 4.7.2's.

const FB_TEXT := preload("text.gd")
const BEGINNER := "beginner"
const SIMPLE := "simple"
const FULL := "full"
## The view of an install that never chose one, for every project.
const DEFAULT := BEGINNER
## Every view, in the order the switch lists them: the least of Godot's editor
## first.
const NAMES: Array[String] = [BEGINNER, SIMPLE, FULL]

const CHOICE_FILE := "flockbay_view.cfg"
const CHOICE_SECTION := "view"
const CHOICE_KEY := "name"
## The widths the developer dragged the chat to, one key per view, in the same
## file.
const CHAT_WIDTH_SECTION := "chat_width"
## The narrowest the developer can drag the chat in any view, in pixels at
## 100 %: Full's own width. The chat's band folds its labels to fit it.
const CHAT_LEAST_WIDTH := 400.0

## The parts of the editor's frame a view can put away: the main menu, the run
## bar, the bottom panel, the scene tabs and the whole top row they sit in.
const CHROME: Array[String] = ["MenuBar", "EditorRunBar", "EditorBottomPanel", "EditorSceneTabs", "EditorTitleBar"]
## Godot's main menu: Scene, Project, Debug, Editor, Help.
const MENU_BAR := "MenuBar"
## Godot's own run bar: Run Project, Pause, Stop, Run Current Scene, Run
## Specific Scene, Movie Maker and remote deploy.
const RUN_BAR := "EditorRunBar"
## The tabs of the open scenes.
const SCENE_TABS := "EditorSceneTabs"
## The editor's top row: the main menu, the row of screens, the run bar and
## what plugins add there (the view switch, "Disconnected from Flockbay").
const TITLE_BAR := "EditorTitleBar"
const PROFILE_FORMAT := "{\"type\":\"feature_profile\",\"disabled_features\":[%s],\"disabled_classes\":[],\"disabled_editors\":[],\"disabled_properties\":[]}"
## Asset Store, Godot's own Game tab, Import and History. The Scene dock, the
## Node dock, the Inspector, FileSystem and the Script editor stay: a developer
## reads what a turn added in the scene tree and the Inspector, connects a
## signal, drags a scene in from FileSystem, and a script opens where Godot
## opens it.
const SIMPLE_DISABLED_FEATURES: Array[String] = ["asset_lib", "game", "import_dock", "history_dock"]
## Beginner turns off what Simple does, and the Script editor: a script is
## Flockbay's to write and fix there, and a GDScript error reaches the chat
## (the Play failed card, the turn's own failure). The Scene dock and the
## Inspector are closed, not disabled (`closes_other_docks`).
const BEGINNER_DISABLED_FEATURES: Array[String] = ["script", "asset_lib", "game", "filesystem_dock", "import_dock", "history_dock", "signals_dock", "groups_dock"]
## Full turns off one thing: Godot's own Game tab. Play is the app's, and it
## plays in Flockbay's Game screen, which sits where Godot's would.
const FULL_DISABLED_FEATURES: Array[String] = ["game"]

var name := DEFAULT


func _init(view_name: String = DEFAULT) -> void:
	name = view_name if view_name in NAMES else DEFAULT


## The words the switch shows for a view: one name for each, everywhere.
static func title_of(view_name: String) -> String:
	match view_name:
		BEGINNER:
			return FB_TEXT.VIEW_BEGINNER
		FULL:
			return FB_TEXT.VIEW_FULL
	return FB_TEXT.VIEW_SIMPLE


## The line each view's entry says in the switch's tooltip.
static func detail_of(view_name: String) -> String:
	match view_name:
		BEGINNER:
			return FB_TEXT.VIEW_BEGINNER_DETAIL
		FULL:
			return FB_TEXT.VIEW_FULL_DETAIL
	return FB_TEXT.VIEW_SIMPLE_DETAIL


## The view this install chose, or the default when it never chose one.
static func stored() -> String:
	var file := ConfigFile.new()
	if file.load(_choice_path()) != OK:
		return DEFAULT
	var chosen := str(file.get_value(CHOICE_SECTION, CHOICE_KEY, DEFAULT))
	return chosen if chosen in NAMES else DEFAULT


## Keeps the choice for the next editor this install opens. False when the
## file could not be written; the view still changes for this session.
static func store(view_name: String) -> bool:
	var file := ConfigFile.new()
	# The file also keeps the chat's widths.
	file.load(_choice_path())
	file.set_value(CHOICE_SECTION, CHOICE_KEY, view_name)
	return file.save(_choice_path()) == OK


## Keeps the width the developer dragged the chat to in `view_name`, for the
## next editor this install opens. False when the file could not be written.
static func store_chat_width(view_name: String, width: float) -> bool:
	var file := ConfigFile.new()
	file.load(_choice_path())
	file.set_value(CHAT_WIDTH_SECTION, view_name, roundf(maxf(width, CHAT_LEAST_WIDTH)))
	return file.save(_choice_path()) == OK


static func _choice_path() -> String:
	return EditorInterface.get_editor_paths().get_config_dir().path_join(CHOICE_FILE)


## The feature profile's name in the editor's own list. One per view, so the
## editor's list holds each and a switch only selects.
func profile_name() -> String:
	match name:
		BEGINNER:
			return "flockbay_beginner"
		FULL:
			return "flockbay_full"
	return "flockbay"


## The feature profile as the editor reads it from disk.
func profile_text() -> String:
	return _profile(_disabled_features())


func _disabled_features() -> Array[String]:
	match name:
		BEGINNER:
			return BEGINNER_DISABLED_FEATURES
		FULL:
			return FULL_DISABLED_FEATURES
	return SIMPLE_DISABLED_FEATURES


## The classes among `CHROME` this view keeps hidden. Every view hides the
## run bar: Play is the app's, one fresh run in the Game screen, and the run
## bar starts Godot's own runner. Simple and Full keep the main menu, the
## bottom panel, where Output and the Debugger show a GDScript error, and the
## scene tabs, the way back from a scene opened in the Scene dock. Beginner
## hides all of it: it has no Scene dock to open another scene from, and the
## chat says what Output would.
func hidden_chrome() -> Array[String]:
	if name == BEGINNER:
		return CHROME
	var only_the_run_bar: Array[String] = [RUN_BAR]
	return only_the_run_bar


## Whether the view shows the tabs of the open scenes. A view without them
## has no way from one open scene to another.
func has_scene_tabs() -> bool:
	return not SCENE_TABS in hidden_chrome()


## Whether the shortcuts and palette commands of Godot's own runner (Run
## Project, Run Specific Scene, Stop, whatever keys they carry) are answered
## with the app's Play and Stop. Simple and Beginner answer F5, F8 and Run
## Current Scene alone (plugin.gd `_input`).
func answers_run_shortcuts() -> bool:
	return name == FULL


## The chat dock's width in this view, in pixels at 100 %, before it gives up
## any to fit Godot's docks beside it (dock_layout.gd `fit_chat`): the width
## the developer last dragged it to in this view, or the view's own
## (`view_chat_width`).
func chat_width() -> float:
	var file := ConfigFile.new()
	if file.load(_choice_path()) == OK:
		var chosen: Variant = file.get_value(CHAT_WIDTH_SECTION, name, 0.0)
		if (chosen is float or chosen is int) and float(chosen) >= CHAT_LEAST_WIDTH:
			return float(chosen)
	return view_chat_width()


## The width the chat starts at in this view, in pixels at 100 %. In Full it
## gives up 40 to Godot's docks from the start: at 400 Godot's own arrangement
## fits beside the chat on a 1920 wide screen at Windows' 125 % scale (1,536
## at 100 %). Beginner has no dock beside the chat, only Game, so it
## starts as wide as its band at its widest: the game running, with every
## label shown and a game's name of about a dozen letters in full.
func view_chat_width() -> float:
	if name == FULL:
		return 400.0
	return 620.0 if name == BEGINNER else 440.0


## The narrowest the developer can drag the chat in this view
## (`CHAT_LEAST_WIDTH`), in pixels at 100 %.
func chat_least_width() -> float:
	return minf(CHAT_LEAST_WIDTH, view_chat_width())


## Whether the Game screen's bar carries Godot's Game view controls (Suspend,
## Next Frame, Input / 2D / 3D, the camera override) while a game attached to
## the Debugger runs. Godot's own Game view is off in every view, Play being
## the app's, so these are its toolbar there. Beginner has no Remote tree or
## Inspector for a selection to land in.
func has_game_tools() -> bool:
	return name != BEGINNER


## Whether the Game screen's bar leads with the plan's next step while a game
## runs. A run toolbar holds run controls: in Simple and Full the step stays
## on the card above the composer.
func has_next_step_on_bar() -> bool:
	return name == BEGINNER


## Whether every dock but the chat is closed, and closed again when the editor
## opens one: Beginner's. The other views leave the docks to Godot and the
## developer, as in any Godot editor, Simple keeping the chat's column.
func closes_other_docks() -> bool:
	return name == BEGINNER


## Whether the chat is a dock like any of Godot's: Full's. It closes, moves
## and floats as the developer puts it, shows its tab, is listed in Editor >
## Editor Docks, and Focus Chat (Ctrl+Alt+I) brings it back. Beginner and
## Simple keep it the editor's left column, open, docked and its own.
func chat_docks_like_any() -> bool:
	return name == FULL


## Whether the view shows a screen's button in the editor's row of screens
## (2D, 3D, Script, a plugin's own). Beginner shows only the screens Flockbay
## adds (`flockbay_screens`, by name); every other view shows what its feature
## profile leaves.
func shows_screen(screen: String, flockbay_screens: Array[String]) -> bool:
	if name != BEGINNER:
		return true
	return screen in flockbay_screens


## Whether the view keeps a feature of Godot's editor, by the name its
## feature profile knows it by ("script", "asset_lib", ...).
func keeps(feature: String) -> bool:
	return not feature in _disabled_features()


## Editor settings that differ by view, on top of the host plugin's own.
func settings() -> Dictionary:
	if name != FULL:
		return {
			# Offline: no asset library, no update check. The WebView is unaffected.
			"network/connection/network_mode": 0,
		}
	return {
		# Online, so the Asset Store loads.
		"network/connection/network_mode": 1,
		# 0 is Disable Update Checks. The engine is bundled and pinned: a newer
		# Godot offered here is one the app does not run.
		"network/connection/check_for_updates": 0,
	}


static func _profile(disabled: Array[String]) -> String:
	var quoted := PackedStringArray()
	for feature in disabled:
		quoted.append("\"%s\"" % feature)
	return PROFILE_FORMAT % ",".join(quoted)
