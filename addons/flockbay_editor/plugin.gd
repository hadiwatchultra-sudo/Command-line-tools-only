@tool
extends EditorPlugin
## Flockbay's editor plugin. When the app opens a project it launches the
## bundled Godot editor on it with the bridge's port and token in the
## environment; this plugin then turns that editor into the project screen:
## the chat in a dock on the left, a Game panel the app puts the running game
## over with Play and Stop above it (and F5 / F8 anywhere), and the 2D / 3D /
## Game switcher. How much of Godot's own editor stays around them is the view
## (hosted_view.gd): Simple puts the rest away, Full keeps it. Switching
## screens only shows and hides; Play is the app's, whoever presses it. It
## also keeps the editor's line to the app (app_link.gd).
##
## In any other editor — the app's headless import runs, or someone's own
## Godot — it does nothing but keep Flockbay's own files out of an export
## (export_filter.gd).
##
## The behaviour is checked in the editor, not by a unit test. The class and
## node names it reaches for are Godot 4.7 internals: re-check them on every
## Godot bump.

## Every message from the app this plugin does not act on itself, and the
## turn ending, for the editor's pages (screen_page.gd), which find this
## plugin through `HOST_META`.
signal app_message(what: String, body: Dictionary)

## Where the editor's pages find this plugin. They load in no set order, so
## each looks for this until it is there.
const HOST_META := "flockbay_editor_host"

## Every script the add-on preloads, and every inner class, carries an Fb name.
## Godot resolves a type annotation to a game's global `class_name` before a
## script's own constant, so a game that declares `class_name WorldView` would
## otherwise stop this plugin from compiling. The add-on declares no
## `class_name` of its own.
const FbChatAway := preload("chat_away.gd")
const FbExportFilter := preload("export_filter.gd")
## The WebView extension the chat dock shows its page in. The add-on's
## .gdignore keeps it out of the project's extension list, so no export and no
## run of the game carries it: the editor the app hosts loads it here
## (`_load_webview`).
const WEBVIEW_DESCRIPTOR := "flockbay_webview.gdextension"
## The chat dock and the layout around it, which extend and name Godot 4.6's
## EditorDock: loaded by path, and only where it exists (`_add_chat_dock`).
const CHAT_DOCK_SCRIPT := "chat_dock.gd"
const DOCK_LAYOUT_SCRIPT := "dock_layout.gd"
const FbEditorSelection := preload("editor_selection.gd")
## Ask Flockbay in the right-click menus, an EditorContextMenuPlugin (Godot
## 4.4): loaded by path, and only where that class exists (`_watch_selection`).
const ASK_MENU_SCRIPT := "ask_menu.gd"
const FbProjectMenu := preload("project_menu.gd")
const FbAppLink := preload("app_link.gd")
const FbBusy := preload("busy.gd")
const FbAgent := preload("agent/agent.gd")
const FbDebug := preload("agent/debug.gd")
const FbProjectFile := preload("project_file.gd")
const FbProjectRead := preload("agent/project.gd")
const FbHostedView := preload("hosted_view.gd")
const FbCompat := preload("editor_compat.gd")
const FbOutputDrawer := preload("output_drawer.gd")
const FbActivity := preload("activity.gd")
const FbScriptSync := preload("script_sync.gd")
## The words the plugin shows, generated from the app's TEXT.editorHost so the
## editor and the app say the same thing (text.gd says how to regenerate it).
const FB_TEXT := preload("text.gd")

## Editor settings in every view, each written only when it differs: all of them
## on the first editor this install opens, then only SETTINGS_EVERY_LAUNCH, so
## the rest are the developer's to change. The view adds its own
## (hosted_view.gd `settings`). They land in the app's redirected %APPDATA%,
## never in a creator's own Godot.
const SETTINGS := {
	# The app embeds the game itself, and Godot's runner is only ever handed
	# `--version` (`_run_scene`), which must not be embedded. Whether the next
	# run is embedded is the Game screen's Embed Game on Next Play.
	"run/window_placement/game_embed_mode": -1,
	# Action on Play is left to the developer: the app's Play honours it
	# (agent/debug.gd `_open_on_play`), Output by default as in Godot.
	"run/bottom_panel/action_on_stop": 0,
	# Off. On, the editor re-scans the whole project every 0.5 s while it is
	# unfocused (editor_node.cpp:8829-8832) -- and it is unfocused whenever the
	# creator is in the chat, because the dock's WebView2 is another process.
	# Those scans import and re-save files while Director's Stage tools are
	# still writing them, and a file the editor re-saves is then refused as
	# owned_artifact_drift. The editor still scans when
	# the creator comes back to it, and when the app asks (Play, `scan`).
	"interface/editor/behavior/import_resources_when_unfocused": false,
	"text_editor/behavior/files/auto_reload_scripts_on_external_change": true,
	"interface/scene_tabs/restore_scenes_on_load": true,
	# An enum in 4.7 ("Auto,Enabled,Disabled"), not a bool: 2 is Disabled.
	"interface/editor/appearance/show_update_spinner": 2,
	"interface/editor/behavior/save_on_focus_loss": false,
}
## The SETTINGS the app depends on, written on every launch: the runner is only
## ever handed `--version`, which must not be embedded; the editor loses focus
## to the chat whenever the creator types there, and a scan or a save then
## re-saves files the AI is writing; and the AI's edits reach an open script
## without a prompt.
const SETTINGS_EVERY_LAUNCH := [
	"run/window_placement/game_embed_mode",
	"interface/editor/behavior/import_resources_when_unfocused",
	"interface/editor/behavior/save_on_focus_loss",
	"text_editor/behavior/files/auto_reload_scripts_on_external_change",
]
## There once an editor of this install has written all of SETTINGS, in the
## editor's own config folder.
const SETTINGS_WRITTEN_FILE := "flockbay_settings_written"
## The developer's own Godot settings the app leaves for this editor as it
## starts (commands_reveal.rs `seed_own_godot_settings`), by series, in the
## editor's own config folder.
const OWN_SETTINGS_SEED_FILE := "flockbay_own_settings-%d.%d.json"
## There while this project's saved dock layout is the developer's own
## arrangement (see `_note_whose_layout`). In the editor's own cache folder,
## which is never scanned, exported or Stage's.
const DOCKS_KEPT_FILE := "res://.godot/flockbay/docks-kept"
## The developer's own dock layout for this project: the `docks` sections of
## the editor's saved layout, kept while they are the developer's, before a
## view that closes the docks saves every dock closed. Put back as the editor
## exits and when a view that keeps the docks takes over, so the project opens
## with the developer's docks in their own Godot and in Standard and Full.
## Uninstall puts it back too (project_removal.rs), for an editor that crashed.
const DOCKS_OWN_FILE := "res://.godot/flockbay/docks-own.cfg"
## A saved layout's docks: this section and one per dock under it.
const LAYOUT_DOCKS := "docks"
const GAME_SCREEN := "Game"
## The Game screen's background before a game covers it: the editor theme's
## own dark panel colour, so it follows the theme preset like the editor's
## other screens.
const GAME_PANEL_COLOR := &"dark_color_2"
## The Game screen's own bar, above the game, at this height times the
## editor's scale.
const GAME_BAR_HEIGHT := 32
## How long a Play waits for the app's answer before the Game screen says so.
## The editor's own work in that time (an import, a scan) is not counted: the
## app's Play waits on it too, and says nothing until it ends.
const START_LIMIT_MSEC := 30000
## How long the line may take to open after the editor starts before it is
## called down. Opening is a loopback connect, well under a second.
const LINK_OPEN_GRACE_MSEC := 10000
## What comes next, in the bar while a game runs: the first step still to do
## (TEXT.NEXT_STEP), shortened to this many characters. It sends a turn from
## the dock; the game keeps running until the build replaces it.
const NEXT_STEP_MAX_CHARS := 48
## How often, while a game runs, whether it is attached to the Debugger is
## read again for the bar's Game view controls: it attaches a moment after it
## starts.
const GAME_TOOLS_CHECK_MSEC := 250
## Godot's own keys for its Game view's Suspend and Next Frame (F9, F10),
## which the bar's buttons carry while the Game screen shows.
const SUSPEND_GAME_SHORTCUT := "editor/suspend_resume_embedded_project"
const NEXT_FRAME_SHORTCUT := "editor/next_frame_embedded_project"
## The camera override's options, by their ids in its menu.
const CAMERA_RESET_2D := 0
const CAMERA_RESET_3D := 1
## Embed Game on Next Play, by its id in the Embedding Options menu, and where
## Godot keeps it per project (game_view_plugin.cpp): the same key, so the
## project carries the choice to Godot's own editor and back. Godot's own
## embedding stays off (SETTINGS), so nothing but this menu writes it here.
const EMBED_ON_PLAY := 0
const EMBED_META_SECTION := "game_view"
const EMBED_META_KEY := "embed_on_play"
## Where the editor keeps, per project, the controls that were shown across
## the bar until someone pressed something in the game: from then on they are
## one press away on the Controls button, until a build changes them.
const CONTROLS_META_SECTION := "flockbay"
const CONTROLS_META_KEY := "controls_taught"
## Play and Stop in the editor, as in Godot's own run bar. The app runs them,
## so Godot's runner never starts a game of its own.
const PLAY_KEY := KEY_F5
const STOP_KEY := KEY_F8
## Pause Running Project: breaks the game the app attached, or continues it.
const PAUSE_KEY := KEY_F7
const PAUSE_SHORTCUT := "editor/pause_running_project"
## A Play's word for a run on the editor's own `user://` (`userData`): an
## add-on's run of its scene, which reads what the add-on wrote there. Said
## only while that `user://` is the hosted profile's (`_hosted_environment`).
const EDITOR_USER_DATA := "editor"
## The editor's own shortcuts for its runner, by the names its settings keep
## them under (a developer can give any of them another key): Run Project and
## Stop, and the two that run one scene on its own.
const RUN_PROJECT_SHORTCUT := "editor/run_project"
const STOP_SHORTCUT := "editor/stop_running_project"
## Written as the editor exits on a restart into this project (Reload Current
## Project, Save & Restart): the app reads it, removes it and opens the game's
## editor again (commands_editor_host.rs `EDITOR_REOPEN_NOTE`).
const REOPEN_NOTE := "res://.godot/flockbay/reopen-after-exit"
const RUN_CURRENT_SCENE_SHORTCUT := "editor/run_current_scene"
const RUN_SPECIFIC_SCENE_SHORTCUT := "editor/run_specific_scene"
const DISTRACTION_FREE_SHORTCUT := "editor/distraction_free_mode"
## The app's own icon (the 256 px frame of icons/icon.ico), in a folder the
## editor does not import: it is read as a file, not as a project resource.
const MARK := "mark/flockbay-mark.png"
## Godot rewrites the title on every scene load, save, undo step, settings
## change and translation, and a nested progress loop (import) holds its
## title until it ends. A one-second refresh leaves "Godot Engine" showing
## between those rewrites, so this is shorter. The words are the brand.
const TITLE_REFRESH_MSEC := 250
## How long after the editor is up a project with no scene open gets its main
## scene opened: past the editor's own scene restore, which is asynchronous.
const OPEN_MAIN_SCENE_AFTER_MSEC := 1500
## How often each open scene's file is compared with the editor's copy of it.
const SCENE_DISK_CHECK_MSEC := 1000
## How long after a scene is open the screen is chosen for it. Godot opens a
## project's main scene on its own about 2 s after the plugins load, and
## finishes that open on the 3D screen whatever the scene is. A choice made
## on `scene_changed` is overwritten about 15 ms later.
const PICK_SCREEN_AFTER_MSEC := 750
## The longest the chat waits for its page before it is shown anyway, so a page
## that never loads cannot keep the creator from the chat.
const CHAT_WAIT_LIMIT_MSEC := 10000

var _active := false
## In every editor, active or not (export_filter.gd).
var _export_filter: EditorExportPlugin = null
var _port := ""
var _token := ""
var _chat_id := ""
var _webview_data_dir := ""
var _debug_port := ""

## The chat dock (chat_dock.gd, an EditorDock), or null where the editor
## cannot dock the chat (`_can_dock_the_chat`): its scripts are loaded only
## where they compile. Untyped beyond Control for the same reason.
var _dock: Control = null
## What the plugin says the chat through: the dock, or where there is none,
## chat_away.gd, which says it to Flockbay's window through the app.
var _chat: Object = null
## What is selected in the editor, said to the chat (editor_selection.gd).
var _selection: FbEditorSelection = null
## Ask Flockbay in the Scene dock's and the Script editor's right-click menus.
var _ask_menus: Array = []
## Export in Ship… in Godot's Project menu, above Godot's Export….
var _project_menu: FbProjectMenu = null
## When the chat is shown even if its page has not loaded.
var _chat_shown_by_msec := 0
var _link: FbAppLink = null
## The chat's failures (chat_dock.gd `chat_failed`) the app has not heard,
## oldest first, each as its `chatFailed` body. The first can come before the
## line is open: the dock is built before the line is started.
var _chat_failures_unsent: Array[Dictionary] = []
## The chat's WebView2 process failures (chat_dock.gd `webview_process_failed`)
## the app has not heard, oldest first, each as its `webviewFailed` body.
var _webview_failures_unsent: Array[Dictionary] = []
## Why Synchronize Script Changes could not be held off (script_sync.gd
## `hold_failed`), while the app has not heard it, oldest first.
var _script_sync_failures_unsent: Array[String] = []
## Scripts the editor sent to a running game (script_sync.gd `pushed`) while
## the app has not heard of them.
var _script_pushes_unsent := 0
## Why Synchronize Scene Changes could not be held off, and the scene changes
## it kept from a running game (script_sync.gd `hold_failed`, `withheld`),
## while the app has not heard them.
var _scene_sync_failures_unsent: Array[String] = []
var _scene_edits_withheld_unsent := 0
## How long the chat's page took to load (chat_dock.gd `page_loaded`) and to be
## put on screen (`page_on_screen`), each since the dock built its view, while
## the app has not heard them; -1 until each has happened, and both once said.
var _chat_loaded_ms_unsent := -1
var _chat_on_screen_ms_unsent := -1
## Answers an agent's requests (`agentRequest`) to this editor.
var _agent: FbAgent = null
## Tells the app what holds the editor's main thread, before it does.
var _busy: FbBusy = null
## How long the 2D and 3D views are in front and used (activity.gd), and the
## screen in front, by its button's name.
var _activity: FbActivity = null
var _screen := "3D"
## Keeps the editor's copy of the project settings to what project.godot says
## (project_file.gd).
var _project_file: FbProjectFile = null
var _panel: Control = null
## Below the bar: where the app lays the game.
var _game_area: Control = null
## At the Game screen's foot: what the game printed and the errors it
## reported, in every view (output_drawer.gd). The game's area ends above it.
var _output: FbOutputDrawer = null
## Open a second window: an icon at the bar's end while a game runs.
var _second_window_button: Button = null
## Capture: freezes the running game and opens its frame in the chat to mark.
var _capture_button: Button = null
## Godot's Game view controls at the bar's start (hosted_view.gd
## `has_game_tools`): Suspend, Next Frame, Input / 2D / 3D (by
## debug.gd `NODE_TYPE_*`) and the camera override with its menu, sent to the
## attached game through agent/debug.gd.
var _game_tools: HBoxContainer = null
var _suspend_button: Button = null
var _next_frame_button: Button = null
var _node_type_buttons: Array[Button] = []
var _camera_override_button: Button = null
var _camera_menu: MenuButton = null
## Godot's Embedding Options, and Embed Game on Next Play as the project keeps
## it: on, the app puts the next run in the Game screen; off, the next run
## opens in a window of its own. The app hears it in `gamePanel`.
var _embed_menu: MenuButton = null
var _embed_on_play := true
## What they were last set to in this run. Every run starts as Godot's runner
## starts one: running, the game taking input, its own camera.
var _game_suspended := false
var _game_node_type := 0
var _game_camera_override := false
## Whether a game is attached to the Debugger, read again every
## GAME_TOOLS_CHECK_MSEC while one runs.
var _game_attached := false
var _next_game_tools_check_msec := 0
## The game's own controls, read from the project's [input] section when a game
## starts: in the status line until the first press (taught), and whenever the
## developer presses the Input Map button (asked).
var _controls_button: Button = null
var _controls: PackedStringArray = PackedStringArray()
var _controls_taught := false
var _controls_asked := false
## The bar's one line while a game runs (`_show_status`): cut with "…", and
## whole on hover.
var _status_label: Label = null
## A line the app put in the bar for the running game (the first build's work
## so far); cleared when that game ends.
var _bar_note := ""
## What Godot skipped in the run (an add-on or autoload, and why), said
## beside the app's other lines rather than in place of them; cleared when
## a game starts or ends.
var _bar_skipped := ""
## What comes next while a game runs (TEXT.NEXT_STEP): the step's button, the
## bar's lead control. While the change it sent builds, the status line says
## so instead. The app says which chat it sends to, the step and its source
## (`gameNext`).
var _next_button: Button = null
var _next_chat_id := ""
var _next_step := ""
var _next_source := ""
var _next_working := false
## The Game screen's own words under the bar: TEXT.GAME_PANEL_IDLE, why the
## last Play had nothing to run, or what a start is waiting on.
var _game_label: Label = null
## Whether those words are a start's: they go back to TEXT.GAME_PANEL_IDLE
## when the start ends with nothing else to say.
var _game_label_starting := false
## Play under those words while no game runs or starts: the screen's one
## action. Play, Reload and Stop themselves are the chat's band, F5 and F8.
var _idle_play_button: Button = null
## The editor's own run is held while the app runs the add-on's scene it
## named (`_run_scene`), and whether that run has started since.
var _editor_run_held := false
var _held_run_started := false
## APPDATA and LOCALAPPDATA as the app started this editor, naming its own
## profile, while the processes it starts are handed the developer's own;
## put back as the plugin leaves. Empty while nothing was handed over.
var _hosted_environment := {}
## The startup lock Godot wrote in the hosted profile's `user://` as this editor
## started, until the plugin removes it once the editor has loaded: Godot
## removes it then too, but in the folder APPDATA names at that moment.
var _hosted_lock := ""
## What a start the app is making waits on, as the chat's page says it
## (`gameStarting`): "Starting the game", "Downloading the .NET SDK 42%".
## Empty while no start is under way.
var _start_line := ""
var _game_button: Button = null
## What the app last said about the game: running since `gameStarted`, until
## `gameEnded`; stale once the world changed under it.
var _game_running := false
var _game_stale := false
## Synchronize Script Changes, off while a running game could be sent a script
## it was not built from (script_sync.gd).
var _script_sync: FbScriptSync = null
## Synchronize Scene Changes, off by the same rule: a running game could be
## sent a turn's scene changes under its running scripts (script_sync.gd).
var _scene_sync: FbScriptSync = null
## A Play was sent and the app has not answered it (`gameStarted`, or a
## `gameNote` saying why not) within the start's own time.
var _starting := false
## When that Play was pressed, the share of the wait since that was the
## editor's own work, and the last frame the wait was looked at.
var _starting_since_msec := 0
var _starting_busy_msec := 0
var _starting_frame_msec := 0
## The editor had work in hand (busy.gd) on the last frame the wait was looked
## at: a frame the editor's main thread spent importing counts as its work,
## though the import has ended by the time the next frame runs.
var _starting_was_busy := false

## The line to the app is down: it was open and closed, a message to the app
## could not be sent, or it never opened within `LINK_OPEN_GRACE_MSEC`.
var _link_down := false
var _link_ever_open := false
var _link_was_open := false
var _link_grace_until_msec := 0
## "Disconnected from Flockbay", in the editor's title bar while the line is down.
var _link_chip: Control = null

## Full or Simple (hosted_view.gd): what of Godot's own editor is put away.
var _view: FbHostedView = null
## The switch between the views, in the editor's title bar.
var _view_switch: OptionButton = null

## The frame's parts a view can hide, by class. Untyped: the editor can free
## any of these (it rebuilds the main menu when its settings change), and a
## freed object in a typed container errors on read.
var _chrome: Dictionary = {}
## The button for distraction-free mode, put away in every view.
var _distraction_free_button: Button = null
## Puts Godot's docks back beside the chat (dock_layout.gd); null with no dock.
var _dock_layout: RefCounted = null
## The docks are put back as Godot lays them out once the editor's first scan
## has restored the project's saved layout (see `_add_chat_dock`).
var _docks_due_back := false
## When the editor's first scan ended, which is when Godot restores the
## project's saved layout; 0 until then.
var _layout_restored_at_msec := 0
## How long after that a dock found in the chat's column is taken for one the
## saved layout put there (`_keep_chat_column`).
const LAYOUT_RESTORE_MSEC := 10000
## How often the chat's column is checked for another dock, and outside Full
## whether the chat is docked in it.
const CHAT_COLUMN_CHECK_MSEC := 500
var _next_chat_column_check_msec := 0
var _next_chat_home_check_msec := 0
## Moves tried to put the chat back in its column before it is left where it
## is and said: a dock Godot will not move must not be moved without end.
const CHAT_HOME_ATTEMPTS := 2
var _chat_home_attempts := 0
## In a view that closes every dock but the chat (Beginner): the docks it
## closed, each closed again when the editor reopens it, and the dock slots
## looked at every frame for one the editor opened without saying so.
var _watched_docks: Array = []
var _dock_slots: Array = []
## Only when this editor has no DockTabContainer to watch (see _find_dock_slots).
const FULL_DOCK_SWEEP_MSEC := 500
var _next_full_dock_sweep_msec := 0
## The screens Flockbay adds to the editor's row of screens, by the names on
## their buttons: the ones Beginner shows. Publishing Tools is the Ship
## plugin's (ship/ship_plugin.gd), a page of the app beside the docked chat.
const FLOCKBAY_SCREENS: Array[String] = [GAME_SCREEN, FB_TEXT.SHIP]
## The screen buttons the view hid, shown again when a view shows them: only
## these, so a button Godot's feature profile hides stays hidden.
var _hidden_screen_buttons: Array = []

var _panel_sent := false
var _sent_rect := Rect2i()
var _sent_visible := false
var _sent_corner := Vector2i()
var _sent_embed := true

var _applied_title := ""
var _title_due_msec := 0

## When the main scene is opened for a project the editor opened with no
## scene; 0 once done or not needed.
var _open_main_scene_at_msec := 0
## When the screen is chosen for the open scene; 0 once done or not wanted.
var _pick_screen_at_msec := 0

## Scan ids the app asked for whose scan has not started, and those whose
## scan has started and not landed. TURN_SCAN among them is the scan a turn's
## end asks for, which nobody waits on.
const TURN_SCAN := "turn"
var _scan_waiting: Array = []
var _scan_running: Array = []

## Each open scene's file time when the editor's copy last matched the file:
## at first sight, after a save, after a reload. Keyed by path.
var _scene_disk_times: Dictionary = {}
var _next_scene_disk_check_msec := 0

## The scripts and scenes the app found Godot cannot load as a turn ended
## (`worldChanged` `unparsed`). Loading one can end the editor, so while any is
## named the editor reloads no scene or script from disk and the turn's scan is
## not run. Play's own scan comes only after the app has found every changed
## script and scene loadable, so it lifts this.
var _unparsed_scripts := PackedStringArray()

## The editor's frame pace. Godot sleeps between frames for its focused value
## while the editor is the application in front, and for its unfocused value
## (100 ms unless changed) while it is not, set on the focus change itself.
## The chat is another window, so the editor is not in front while the
## creator types there, and an agent's request waits for the next frame. So
## the focused pace is held while the chat has the keyboard, for this long
## after an agent's request arrives, and while a turn runs on this game (the
## app's `turn {running}`); the unfocused one is Godot's only while another
## application is in front and none of that holds.
const AGENT_PACE_MSEC := 5000
const FOCUSED_SLEEP_SETTING := "interface/editor/timers/low_processor_mode_sleep_usec"
const UNFOCUSED_SLEEP_SETTING := "interface/editor/timers/unfocused_low_processor_mode_sleep_usec"
## Whether the editor is the application in front, as Godot's own focus
## notifications say: in front until told otherwise, as Godot starts.
var _in_front := true
var _turn_running := false
var _agent_asked_at_msec := -AGENT_PACE_MSEC
## The focused pace is held by this plugin, not by the editor being in front.
var _pace_held := false


static func _launched_by_app() -> bool:
	return DisplayServer.get_name() != "headless" \
		and OS.get_environment("FLOCKBAY_BRIDGE_PORT") != "" \
		and OS.get_environment("FLOCKBAY_BRIDGE_TOKEN") != ""


func _enter_tree() -> void:
	_export_filter = FbCompat.instance_of(FbExportFilter)
	add_export_plugin(_export_filter)
	# The app's own `--headless --editor --import` runs load this plugin too.
	if DisplayServer.get_name() == "headless":
		set_process(false)
		return
	_port = OS.get_environment("FLOCKBAY_BRIDGE_PORT")
	_token = OS.get_environment("FLOCKBAY_BRIDGE_TOKEN")
	_chat_id = OS.get_environment("FLOCKBAY_CHAT_ID")
	_webview_data_dir = OS.get_environment("FLOCKBAY_WEBVIEW_DATA_DIR")
	_debug_port = OS.get_environment("FLOCKBAY_EDITOR_CHAT_DEBUG_PORT")
	if _port == "" or _token == "":
		print("flockbay_editor: not launched by the app")
		set_process(false)
		return
	_active = true
	_hand_over_the_developers_environment()
	Engine.set_meta(HOST_META, self)
	# Before 4.4 the editor's undo history is reached only through a plugin.
	FbCompat.hand_undo_redo(get_undo_redo())
	# Before the file is copied in: the settings still say what the editor's
	# servers were created from.
	FbProjectRead.note_default_servers()
	# Before the line to the app opens: the app holds its own writes to
	# project.godot until this plugin says hello, and by then whatever the file
	# says is in the editor's copy.
	_project_file = FbProjectFile.new()
	_project_file.follow()
	_script_sync = FbScriptSync.new()
	_script_sync.hold_failed.connect(_on_script_sync_hold_failed)
	_script_sync.changed.connect(_send_script_sync)
	_script_sync.pushed.connect(_on_script_pushed)
	add_debugger_plugin(_script_sync.games)
	_scene_sync = FbScriptSync.new(FbScriptSync.SCENES)
	_scene_sync.hold_failed.connect(_on_scene_sync_hold_failed)
	_scene_sync.changed.connect(_send_scene_sync)
	_scene_sync.withheld.connect(_on_scene_edit_withheld)
	add_debugger_plugin(_scene_sync.games)
	var scene_history := FbCompat.undo_redo()
	scene_history.history_changed.connect(_scene_sync.note_history_step)
	scene_history.version_changed.connect(_scene_sync.note_history_step)
	resource_saved.connect(_on_resource_saved)
	EditorInterface.get_resource_filesystem().resources_reload.connect(_on_resources_reload)
	_view =FbHostedView.new(FbHostedView.stored())
	_apply_window_icon()
	_apply_feature_profile()
	_apply_settings()
	_import_seeded_settings()
	_find_chrome()
	_load_webview()
	_add_chat_dock()
	_register_commands()
	_add_project_menu_item()
	_add_link_chip()
	_add_view_switch()
	_chat_shown_by_msec = Time.get_ticks_msec() + CHAT_WAIT_LIMIT_MSEC
	_add_game_panel()
	_place_game_button()
	_start_app_link()
	_watch_title()
	_apply_title(true)
	_activity = FbActivity.new()
	# Only to see input reach the views (`_forward_3d_gui_input`): every event
	# goes on to the editor.
	set_input_event_forwarding_always_enabled()
	_open_main_scene_at_msec = Time.get_ticks_msec() + OPEN_MAIN_SCENE_AFTER_MSEC
	_pick_screen_at_msec = _open_main_scene_at_msec + PICK_SCREEN_AFTER_MSEC


func _exit_tree() -> void:
	if _export_filter != null:
		remove_export_plugin(_export_filter)
		_export_filter = null
	if not _active:
		return
	_let_go_of_editor_run()
	_active = false
	# The hosted profile again, for what Godot writes as it exits (the startup
	# lock's removal, the pipeline cache) and any editor it starts after.
	for key: String in _hosted_environment:
		OS.set_environment(key, str(_hosted_environment[key]))
	_hosted_environment.clear()
	if _script_sync != null:
		_script_sync.release()
		remove_debugger_plugin(_script_sync.games)
		EditorInterface.get_resource_filesystem().resources_reload.disconnect(_on_resources_reload)
		_script_sync = null
	if _scene_sync != null:
		_scene_sync.release()
		remove_debugger_plugin(_scene_sync.games)
		var scene_history := FbCompat.undo_redo()
		if scene_history.history_changed.is_connected(_scene_sync.note_history_step):
			scene_history.history_changed.disconnect(_scene_sync.note_history_step)
		if scene_history.version_changed.is_connected(_scene_sync.note_history_step):
			scene_history.version_changed.disconnect(_scene_sync.note_history_step)
		_scene_sync = null
	if Engine.has_meta(HOST_META):
		Engine.remove_meta(HOST_META)
	if _link != null:
		# The editor is going away: a close the creator confirmed, or the
		# app's close once everything open was saved. Not sent on the close
		# request itself — the editor handles that first, and on a clean close
		# it frees this plugin before the notification reaches it
		# (editor_node.cpp:1080 → _exit_editor → unload_editor_addons,
		# :4192-4211, on Godot 4.7.2); with unsaved scenes it asks first, and
		# the creator can still cancel.
		_link.send_editor("closing", {})
		_link.flush()
		_link.close()
		_link = null
	# Reload Current Project, Quit to Project List and Save & Restart end this
	# editor and have the engine start another as it exits, one the app did
	# not start and does not watch. The engine is told to start it only after
	# its plugins are unloaded (`EditorNode::_restart_editor`, editor_node.cpp
	# :6740-6785), so the order is taken back at the end of this frame: the
	# editor closes, as any close does. A restart into this project (Reload
	# Current Project, Save & Restart) leaves REOPEN_NOTE, and the app opens
	# the game's editor again once this one has exited; Quit to Project List
	# leaves none, and the developer is back in the app. A lambda, not a
	# method: it runs after this plugin is freed.
	var note := REOPEN_NOTE
	(func () -> void:
		if not OS.is_restart_on_exit_set():
			return
		var into := OS.get_restart_on_exit_arguments()
		OS.set_restart_on_exit(false)
		if into.has("--project-manager") or into.has("-p"):
			return
		DirAccess.make_dir_recursive_absolute(note.get_base_dir())
		var file := FileAccess.open(note, FileAccess.WRITE)
		if file != null:
			file.store_string("{}")
			file.close()
	).call_deferred()
	if is_instance_valid(_distraction_free_button):
		_distraction_free_button.visible = true
	_agent = null
	_unregister_commands()
	if _project_menu != null:
		_project_menu.detach()
		_project_menu = null
	for menu: Object in _ask_menus:
		call(&"remove_context_menu_plugin", menu)
	_ask_menus.clear()
	_selection = null
	if _busy != null:
		_busy.close()
		_busy = null
	if _activity != null:
		_activity.flush()
		_activity = null
	_project_file = null
	var filesystem := EditorInterface.get_resource_filesystem()
	if filesystem.sources_changed.is_connected(_on_scan_finished):
		filesystem.sources_changed.disconnect(_on_scan_finished)
	var root := get_tree().root
	if root.size_changed.is_connected(_on_window_resized):
		root.size_changed.disconnect(_on_window_resized)
	if scene_changed.is_connected(_retitle_soon):
		scene_changed.disconnect(_retitle_soon)
	# EditorPlugin.scene_saved is Godot 4.3's.
	if has_signal(&"scene_saved"):
		if is_connected(&"scene_saved", _retitle_soon):
			disconnect(&"scene_saved", _retitle_soon)
		if is_connected(&"scene_saved", _note_scene_matches_disk):
			disconnect(&"scene_saved", _note_scene_matches_disk)
	var undo_redo := FbCompat.undo_redo()
	if undo_redo.version_changed.is_connected(_retitle_soon):
		undo_redo.version_changed.disconnect(_retitle_soon)
	if is_instance_valid(_disk_changed) and _disk_changed.confirmed.is_connected(_note_open_scenes_match_disk):
		_disk_changed.confirmed.disconnect(_note_open_scenes_match_disk)
	if is_instance_valid(_disk_changed) and _disk_changed.visibility_changed.is_connected(_on_disk_changed_shown):
		_disk_changed.visibility_changed.disconnect(_on_disk_changed_shown)
	_stop_closing_docks()
	_put_back_own_layout()
	_show_hidden_screen_buttons()
	for part: Variant in _chrome.values():
		if is_instance_valid(part):
			(part as Control).visible = true
	_chrome.clear()
	if _view_switch != null:
		remove_control_from_container(CONTAINER_TOOLBAR, _view_switch)
		_view_switch.queue_free()
		_view_switch = null
	if _link_chip != null:
		remove_control_from_container(CONTAINER_TOOLBAR, _link_chip)
		_link_chip.queue_free()
		_link_chip = null
	if _main_scene_dialog != null:
		_main_scene_dialog.queue_free()
		_main_scene_dialog = null
		_main_scene_select_current = null
	if _main_scene_picker != null:
		_main_scene_picker.queue_free()
		_main_scene_picker = null
	if _dock != null:
		call(&"remove_dock", _dock)
		_dock.queue_free()
		_dock = null
	_chat = null
	if _panel != null:
		_panel.queue_free()
		_panel = null
		_game_area = null
		_game_label = null
		_idle_play_button = null
		_second_window_button = null
		_capture_button = null
		_game_tools = null
		_suspend_button = null
		_next_frame_button = null
		_node_type_buttons.clear()
		_camera_override_button = null
		_camera_menu = null
		_controls_button = null
		_status_label = null
		_next_button = null


func _process(delta: float) -> void:
	# A frame the editor runs from inside this plugin's own save of scenes (its
	# progress bar runs the main loop) is sat out: the save is asked for from
	# this function, and going on here would ask for it again, without end.
	if not _active or _saving_scenes:
		return
	_project_file.poll()
	_keep_chrome_hidden()
	_keep_other_docks_closed()
	_keep_chat_dock_open()
	_keep_chat_tabs_hidden()
	_keep_chat_column()
	_keep_screens_the_view_shows()
	_note_main_screen_focus()
	_reload_what_changed_on_disk()
	if Time.get_ticks_msec() >= _next_scene_disk_check_msec and _unparsed_scripts.is_empty():
		_next_scene_disk_check_msec = Time.get_ticks_msec() + SCENE_DISK_CHECK_MSEC
		_reload_scenes_changed_on_disk()
		_look_at_scripts_changed_on_disk()
	# Distraction-free (Ctrl+Shift+F11) hides every dock, the chat dock
	# included (editor_node.cpp:6876). It stays off.
	if EditorInterface.is_distraction_free_mode_enabled():
		EditorInterface.set_distraction_free_mode(false)
	_link.poll()
	_watch_app_line()
	# After the line is read: the sleep after this frame already follows a
	# request that arrived in it.
	_keep_the_pace()
	_watch_the_start()
	# After the line is read: a request Godot cancelled mid-wait is asked again
	# or answered this frame.
	if _agent != null:
		_agent.poll()
	_watch_game_attached()
	_run_scans()
	_update_game_panel()
	_apply_title(false)
	_open_main_scene_once()
	_pick_screen_once()
	# After everything above that starts work: a scan asked for this frame is
	# said before the frames it holds.
	_busy.poll()
	_activity.tick(delta, not is_playing() and _screen in ["2D", "3D"] and get_window().has_focus())
	_show_the_chat_when_it_can_take_input()


func _forward_3d_gui_input(_camera: Camera3D, event: InputEvent) -> int:
	if _activity != null:
		_activity.note_input(event)
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _forward_canvas_gui_input(event: InputEvent) -> bool:
	if _activity != null:
		_activity.note_input(event)
	return false


## The chat's page is shown as soon as it can take the creator's input, or at
## the wait limit. On Windows the chat is a window of its own, on its own
## thread, and takes input whatever the editor's main thread is doing, so it is
## shown the moment its page has loaded. Elsewhere it is a child window of the
## editor's window, shown from the first frame the plugin runs.
func _show_the_chat_when_it_can_take_input() -> void:
	if _dock == null or _dock.page_shown():
		return
	var ready: bool = _dock.page_is_loaded() if _chat_has_its_own_thread() else true
	if ready or Time.get_ticks_msec() >= _chat_shown_by_msec:
		_dock.show_page()


static func _chat_has_its_own_thread() -> bool:
	return OS.get_name() == "Windows"


## Coming back to the editor tells the app the editor is the one of the two in
## front.
func _notification(what: int) -> void:
	if not _active:
		return
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_in_front = false
			# Godot has just set its unfocused pace; a held one is put back on
			# this frame's `_process`.
			_pace_held = false
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_in_front = true
			send_to_app("focusIn", {})


## Holds the focused frame pace while someone works through the editor from
## outside it (see `AGENT_PACE_MSEC`), and gives the pace back to Godot's
## unfocused value once nothing does and another application is in front.
func _keep_the_pace() -> void:
	var working: bool = _turn_running \
		or Time.get_ticks_msec() - _agent_asked_at_msec < AGENT_PACE_MSEC \
		or (_dock != null and _dock.page_has_keyboard())
	if _in_front or working == _pace_held:
		_pace_held = working and not _in_front
		return
	_pace_held = working
	var setting := FOCUSED_SLEEP_SETTING if working else UNFOCUSED_SLEEP_SETTING
	OS.low_processor_usage_mode_sleep_usec = int(EditorInterface.get_editor_settings().get_setting(setting))


## F5 is Play and F8 is Stop anywhere in the editor, the keys Godot's own run
## bar answers. Taken here, ahead of every shortcut, and marked handled: the
## app runs the game, and Godot's runner must never start a second one it
## does not know about.
##
## Run Current Scene (F6 unless changed) is the app's Play of the scene open in
## the editor, in every view: the Game screen runs that scene in place of the
## main scene, as Godot's runner does. A scene never saved has no path to run,
## so the main scene runs and a toast says why.
##
## A view that answers the runner's own shortcuts (hosted_view.gd) takes more
## than those keys. Whatever key the developer gave Run Project or Stop in the
## editor's shortcuts is Play or Stop, and Run Specific Scene (Ctrl+Shift+F5
## unless changed) runs the open scene too. And the command palette runs a
## command by handing the window its shortcut (an `InputEventShortcut`,
## editor_command_palette.cpp:268-300), so Run Project, Run Current Scene and
## Run Specific Scene picked there arrive here as well and get the same answer.
func _input(event: InputEvent) -> void:
	if not _active or not (event is InputEventKey or event is InputEventShortcut):
		return
	var keycode := (event as InputEventKey).keycode if event is InputEventKey else KEY_NONE
	var by_shortcut := _view != null and _view.answers_run_shortcuts()
	var one_scene := _is_editor_shortcut(RUN_CURRENT_SCENE_SHORTCUT, event)
	if by_shortcut and not one_scene:
		one_scene = _is_editor_shortcut(RUN_SPECIFIC_SCENE_SHORTCUT, event)
	var play := one_scene or keycode == PLAY_KEY or (by_shortcut and _is_editor_shortcut(RUN_PROJECT_SHORTCUT, event))
	var stop := not play and (keycode == STOP_KEY or (by_shortcut and _is_editor_shortcut(STOP_SHORTCUT, event)))
	# F7, Pause Running Project: the Debugger's Break on the game the app
	# attached, or Continue when it is stopped. With no game attached the key
	# is the editor's, as it is with no run.
	if not play and not stop and (keycode == PAUSE_KEY or (by_shortcut and _is_editor_shortcut(PAUSE_SHORTCUT, event))):
		if event.is_pressed() and not event.is_echo() and _agent != null and _agent.pause_or_continue_game():
			get_viewport().set_input_as_handled()
		return
	if not play and not stop:
		return
	get_viewport().set_input_as_handled()
	if not event.is_pressed() or event.is_echo():
		return
	if stop:
		_ask_to_stop()
		return
	if not one_scene:
		_ask_to_play("key")
		return
	var scene := _edited_scene_path()
	if scene == "":
		FbCompat.toast(FB_TEXT.RUN_SCENE_UNSAVED, FbCompat.TOAST_INFO)
	_ask_to_play("key", scene)


## The res:// path of the scene open in the editor, or "" when none is open or
## it was never saved.
## A Play that failed before the game's window opened, in Output: the reason,
## then Godot's own lines from the start, its errors in red as Godot prints
## them. Nothing when the start carried no output.
static func _print_failed_start(reason: String, output: Variant) -> void:
	if not (output is Array) or (output as Array).is_empty():
		return
	print_rich("[b]%s[/b]" % reason.replace("[", "[lb]"))
	for line: Variant in output:
		var text := str(line)
		var bare := text.strip_edges()
		if bare.begins_with("ERROR") or bare.begins_with("SCRIPT ERROR") or bare.begins_with("USER ERROR") \
				or bare.begins_with("USER SCRIPT ERROR") or bare.begins_with("Parse Error") or bare.begins_with("FATAL"):
			printerr(text)
		else:
			print(text)


static func _edited_scene_path() -> String:
	var root := EditorInterface.get_edited_scene_root()
	return root.scene_file_path if root != null else ""


static func _is_editor_shortcut(path: String, event: InputEvent) -> bool:
	return FbCompat.matches_shortcut(path, event)


# --- Flockbay's commands: shortcuts and the command palette --------------------

## The one command the editor runs itself: Simple to Full and back, the same
## switch as the title bar's.
const SWITCH_VIEW_COMMAND := "flockbay/switch_view"
## Flockbay's commands in the editor. Each has a shortcut under its `path` in
## Editor Settings › Shortcuts (the Flockbay section), where a developer can
## rebind it, and an entry in Godot's command palette (Ctrl+Shift+P) by its
## name alone: the palette groups it under "Flockbay", its key path's first
## segment (editor_command_palette.cpp), as it groups Godot's own. Its name is
## TEXT's, as the app's Keyboard shortcuts sheet names it. `key` is the default binding,
## KEY_NONE for none.
## `page` is the command's editorCommands.ts name, sent to the chat dock;
## empty for one the editor runs itself. `keyboard` gives the chat the
## keyboard first, for a command whose next step is typing or picking there.
## `ship`, on a command that opens Publishing Tools, is the section it opens
## on, empty for the one it shows already (`_open_ship`).
##
## Only the commands developers reach for many times a session carry a default
## key, each one Godot's editor leaves free (Ctrl+L is Godot's Lock Selected,
## Ctrl+/ its Toggle Comment and Ctrl+, its Go to Previous Breakpoint, so
## Flockbay's take Ctrl+Alt); the rest are one press away in the palette and
## bindable.
const COMMANDS := [
	{"path": "flockbay/focus_chat", "name": FB_TEXT.COMMAND_FOCUS_CHAT, "key": KEY_MASK_CMD_OR_CTRL | KEY_MASK_ALT | KEY_I, "page": "focusComposer", "keyboard": true},
	{"path": "flockbay/new_chat", "name": FB_TEXT.COMMAND_NEW_CHAT, "key": KEY_MASK_CMD_OR_CTRL | KEY_MASK_ALT | KEY_N, "page": "newChat", "keyboard": true},
	{"path": "flockbay/show_chats", "name": FB_TEXT.COMMAND_SHOW_CHATS, "key": KEY_NONE, "page": "showChats", "keyboard": true},
	{"path": "flockbay/stop_turn", "name": FB_TEXT.COMMAND_STOP_TURN, "key": KEY_NONE, "page": "stopTurn", "keyboard": false},
	{"path": "flockbay/pick_model", "name": FB_TEXT.COMMAND_PICK_MODEL, "key": KEY_MASK_CMD_OR_CTRL | KEY_MASK_ALT | KEY_SLASH, "page": "pickModel", "keyboard": true},
	{"path": "flockbay/share_playtest", "name": FB_TEXT.COMMAND_SHARE_PLAYTEST, "key": KEY_NONE, "page": "sharePlaytest", "keyboard": true},
	{"path": "flockbay/open_ship", "name": FB_TEXT.COMMAND_OPEN_SHIP, "key": KEY_NONE, "page": "", "keyboard": false, "ship": ""},
	{"path": "flockbay/open_playtests", "name": FB_TEXT.COMMAND_OPEN_PLAYTESTS, "key": KEY_NONE, "page": "", "keyboard": false, "ship": "playtests"},
	{"path": SWITCH_VIEW_COMMAND, "name": FB_TEXT.COMMAND_SWITCH_VIEW, "key": KEY_NONE, "page": "", "keyboard": false},
	{"path": "flockbay/open_settings", "name": FB_TEXT.COMMAND_OPEN_SETTINGS, "key": KEY_MASK_CMD_OR_CTRL | KEY_MASK_ALT | KEY_COMMA, "page": "openSettings", "keyboard": true},
	# VS Code's key, which Godot's editor binds to nothing.
	{"path": "flockbay/open_terminal", "name": FB_TEXT.COMMAND_OPEN_TERMINAL, "key": KEY_MASK_CMD_OR_CTRL | KEY_QUOTELEFT, "page": "openTerminal", "keyboard": false},
]

## The commands are in the palette (`_list_commands_in_palette`).
var _commands_listed := false
## The control in the editor's main screen that last had the keyboard: the 3D
## or 2D viewport as a rule. It gets the keyboard back when the chat hands it
## over.
var _main_screen_focus: Control = null


## Every command's shortcut, kept as the developer bound it: a binding they
## changed in an earlier editor is loaded into the editor's settings before
## any plugin, and stays. The default is recorded as the shortcut's original,
## which is what the settings save compares against and Reset puts back.
##
## The shortcuts stay registered when the plugin leaves: the editor saves its
## settings after its plugins unload, and a shortcut gone by then would lose
## the developer's binding.
##
## An editor older than 4.6 takes no shortcut from a plugin: there each command
## answers its default key, which cannot be rebound (`_command_shortcut`).
func _register_commands() -> void:
	var settings := EditorInterface.get_editor_settings()
	if FbCompat.keeps_shortcuts():
		for command: Dictionary in COMMANDS:
			var path: String = command["path"]
			var defaults := _default_events(command)
			var shortcut := FbCompat.shortcut(path)
			if shortcut == null:
				shortcut = Shortcut.new()
				shortcut.events = defaults.duplicate()
				settings.call(&"add_shortcut", path, shortcut)
			shortcut.resource_name = command["name"]
			shortcut.set_meta(&"original", defaults.duplicate())
	_list_commands_in_palette()
	settings.settings_changed.connect(_list_commands_in_palette)


## A command's default key as a shortcut's events: none for a command that has
## no default key.
static func _default_events(command: Dictionary) -> Array[InputEvent]:
	var defaults: Array[InputEvent] = []
	var key: int = command["key"]
	if key != KEY_NONE:
		defaults.append(_key_event(key))
	return defaults


## The command's shortcut: the one the editor keeps under its path, or on an
## editor older than 4.6, which keeps none of a plugin's, its default key.
static func _command_shortcut(command: Dictionary) -> Shortcut:
	if FbCompat.keeps_shortcuts():
		return FbCompat.shortcut(command["path"])
	var made := Shortcut.new()
	made.events = _default_events(command)
	return made


## A key with its modifiers (`KEY_MASK_*`) as an editor shortcut's event. Ctrl
## is Cmd on macOS, as Godot's own shortcuts are.
static func _key_event(key: int) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = (key & KEY_CODE_MASK) as Key
	event.command_or_control_autoremap = (key & KEY_MASK_CMD_OR_CTRL) != 0
	event.alt_pressed = (key & KEY_MASK_ALT) != 0
	event.shift_pressed = (key & KEY_MASK_SHIFT) != 0
	return event


## The palette lists each command with its binding as it is now, so it is
## listed again whenever the editor's settings change (a binding changed in
## Editor Settings › Shortcuts among them).
func _list_commands_in_palette() -> void:
	var palette := EditorInterface.get_command_palette()
	for command: Dictionary in COMMANDS:
		var path: String = command["path"]
		if _commands_listed:
			palette.remove_command(path)
		var shortcut := _command_shortcut(command)
		var binding := shortcut.get_as_text() if shortcut != null and shortcut.has_valid_event() else "None"
		palette.add_command(command["name"], path, _run_command.bind(path, "palette"), binding)
	_commands_listed = true


func _unregister_commands() -> void:
	var settings := EditorInterface.get_editor_settings()
	if settings.settings_changed.is_connected(_list_commands_in_palette):
		settings.settings_changed.disconnect(_list_commands_in_palette)
	if not _commands_listed:
		return
	var palette := EditorInterface.get_command_palette()
	for command: Dictionary in COMMANDS:
		palette.remove_command(command["path"])
	_commands_listed = false


## A command's shortcut pressed anywhere in the editor. After the focused
## control has had the key, as Godot's own editor shortcuts are: a key a text
## field types is the field's.
func _shortcut_input(event: InputEvent) -> void:
	if not _active or not event.is_pressed() or event.is_echo():
		return
	for command: Dictionary in COMMANDS:
		var path: String = command["path"]
		var shortcut := _command_shortcut(command)
		if shortcut != null and shortcut.matches_event(event):
			get_viewport().set_input_as_handled()
			_run_command(path, "shortcut")
			return


## Runs the command at `path`, from `how` (`shortcut` or `palette`), which the
## app counts.
func _run_command(path: String, how: String) -> void:
	var command := {}
	for known: Dictionary in COMMANDS:
		if known["path"] == path:
			command = known
	if command.is_empty():
		return
	if _link != null:
		_link.send_editor("uiPressed", {"control": "%s_%s" % [how, path.get_file()]})
	if path == SWITCH_VIEW_COMMAND:
		# The next view in the switch's order, from Full back to Beginner.
		var at := FbHostedView.NAMES.find(view_name())
		_on_view_picked((at + 1) % FbHostedView.NAMES.size())
		return
	if command.has("ship"):
		_open_ship(command["ship"])
		return
	var page: String = command["page"]
	if page == "" or _chat == null:
		return
	if bool(command["keyboard"]):
		_focus_chat()
	# A command that gives the chat the keyboard brings Flockbay's window
	# forward while the chat is there.
	if not _chat.post_command(page, bool(command["keyboard"])):
		print("flockbay_editor: the chat is not loaded; %s was not sent" % page)


## Opens this game's Publishing Tools on `section` (Ship's section name, empty
## for the one it shows already): `openShip` to the app, which shows it where
## the game's chat is. With the chat in this dock that is the editor's own
## Publishing Tools screen (the app answers `showShip`, which the Ship plugin
## takes); with the chat in Flockbay's window, that window. While the line to
## the app is down, a toast says so and nothing opens.
func _open_ship(section: String) -> void:
	var asked := {}
	if section != "":
		asked["section"] = section
	if _link != null and _link.send_editor("openShip", asked):
		return
	_set_link_down(true)
	FbCompat.toast(FB_TEXT.LINK_DOWN_REASON, FbCompat.TOAST_WARNING)


func _add_project_menu_item() -> void:
	_project_menu = FbProjectMenu.new()
	_project_menu.pressed.connect(_export_in_ship)
	_project_menu.attach(FB_TEXT.PROJECT_MENU_EXPORT_IN_SHIP, FB_TEXT.PROJECT_MENU_EXPORT_IN_SHIP_TOOLTIP)


## Export in Ship… pressed in the Project menu: Ship on Export.
func _export_in_ship() -> void:
	if _link != null:
		_link.send_editor("uiPressed", {"control": "project_menu_export_in_ship"})
	_open_ship("export")


## Remembers the control in the main screen that has the keyboard, every frame.
func _note_main_screen_focus() -> void:
	var owner := get_viewport().gui_get_focus_owner()
	# Godot's own screens and the Game screen: one control through 4.7, two from 4.8.
	var in_main_screen := owner != null and (FbCompat.editor_screens().is_ancestor_of(owner) or EditorInterface.get_editor_main_screen().is_ancestor_of(owner))
	if owner != null and owner != _main_screen_focus and in_main_screen:
		_main_screen_focus = owner


## The chat handed the keyboard back (Esc in an empty composer): the editor's
## window comes to the front, which takes the keyboard from the chat's own
## window, and the control the developer last worked in on the main screen
## gets it, else the 3D or 2D viewport on screen.
func _give_keyboard_to_editor() -> void:
	if _dock != null:
		_dock.release_keyboard()
	get_window().grab_focus()
	var target: Control = null
	if is_instance_valid(_main_screen_focus) and _main_screen_focus.is_visible_in_tree():
		target = _main_screen_focus
	else:
		target = _viewport_surface()
	if target != null:
		target.grab_focus()


## The control that takes the keyboard for the 2D or 3D viewport on screen.
## The viewports Godot hands plugins sit in a SubViewportContainer, and beside
## that container is the control the editor focuses when the viewport is
## clicked (4.7's Node3DEditorViewport surface and CanvasItemEditor viewport,
## both FOCUS_ALL). Null when no viewport is on screen.
func _viewport_surface() -> Control:
	var viewports: Array[SubViewport] = [EditorInterface.get_editor_viewport_2d()]
	for index in 4:
		viewports.append(EditorInterface.get_editor_viewport_3d(index))
	for viewport in viewports:
		if viewport == null:
			continue
		var container := viewport.get_parent() as Control
		if container == null or not container.is_visible_in_tree():
			continue
		for child in container.get_parent().get_children():
			var surface := child as Control
			if surface != null and surface != container and surface.focus_mode == Control.FOCUS_ALL and surface.is_visible_in_tree():
				return surface
		return container
	return null


## Called by the editor right before its own runner starts a game, with the
## scene it was asked for and the arguments it would pass, by whatever road it
## was asked: Play This Scene on a scene's tab, a script or another add-on
## calling `EditorInterface.play_main_scene`, `play_current_scene` or
## `play_custom_scene` (a test runner's Run All, a dialogue editor's preview),
## the run bar's own buttons were they ever shown. Every one of them comes
## through here, after the build callbacks and before a process is started
## (`EditorRunBar::_run_scene`, editor_run_bar.cpp:255-375). The build
## callbacks are not told which scene, so this is where the run is taken.
##
## Play is the app's: one fresh run in the Game screen. The app is asked to
## play the scene the run names, as Run Current Scene asks it, or its own Play
## when that is the main scene. Nothing a plugin returns here stops the
## runner, so it is handed `--version` for its arguments: the process it
## starts prints the engine's version and exits before it loads the project
## (`Main::setup`). The arguments the runner would have passed, another
## plugin's among them, do not reach the app's run.
##
## A run of another scene is an add-on's own (a test runner's Run All, a
## dialogue editor's preview): it reads what that add-on wrote in `user://`
## before asking, so the app runs it on the editor's `user://`, and the
## editor's run is held until the app's run of it ends, so
## `is_playing_scene()` reads true while it plays and the add-on reads its
## results when it ends, as with Godot's own runner. Godot itself ends the
## held run when the game's debug session ends
## (`EditorDebuggerNode::_debugger_stopped`), so the debug server the app's
## Play attaches the game to is held open here, before the runner starts one
## of its own on another port: the runner then serves its run on this one's.
## The main scene is the game's own Play, on the game's own saves, and the
## editor's run is stopped on the next idle frame.
func _run_scene(scene: String, args: PackedStringArray) -> PackedStringArray:
	if not _active:
		return args
	if _agent != null and scene != str(ProjectSettings.get_setting("application/run/main_scene", "")):
		_agent.listen_for_debugger()
	_hand_run_to_app.call_deferred(scene)
	return PackedStringArray(["--version"])


func _hand_run_to_app(scene: String) -> void:
	if scene == str(ProjectSettings.get_setting("application/run/main_scene", "")):
		_editor_run_held = false
		_held_run_started = false
		if EditorInterface.is_playing_scene():
			EditorInterface.stop_playing_scene()
		_say_play_is_the_apps()
		_ask_to_play()
		return
	_editor_run_held = EditorInterface.is_playing_scene()
	_held_run_started = false
	# Handed the developer's environment, this editor's `user://` is the one
	# every Play already opens, so the run needs no word for it.
	if not _ask_to_play("", scene, "", EDITOR_USER_DATA if _hosted_environment.is_empty() else ""):
		_let_go_of_editor_run()


## Ends the editor's own run that was held for the app's run of an add-on's
## scene: that run ended, never started, or can no longer be heard of.
func _let_go_of_editor_run() -> void:
	if not _editor_run_held:
		return
	_editor_run_held = false
	_held_run_started = false
	if EditorInterface.is_playing_scene():
		EditorInterface.stop_playing_scene()


func _say_play_is_the_apps() -> void:
	FbCompat.toast(FB_TEXT.PLAY_IS_THE_APPS, FbCompat.TOAST_INFO)


# --- Files changed on disk while the editor has them open ---------------------

## Flockbay, an agent's own tools and Stage write the open scene, scripts and
## project.godot during a turn, and the files on disk are the game. So while
## the editor's copy of a file has no unsaved change, the file wins and nothing
## is asked: a scene is reloaded, a script is reloaded, the project settings
## follow (project_file.gd).
##
## When the editor's copy has an unsaved change, nothing is dropped without the
## developer choosing. Godot's own "Files have been modified outside Godot"
## dialog is what asks: Reload from disk drops their change, Ignore external
## changes saves their copy over the file, and Cancel leaves both as they are
## (editor_node.cpp:1550-1632 for scenes and project settings,
## script_editor_plugin.cpp:803-850 for scripts).

## Godot's dialog for scenes and project settings. It opens when the editor's
## window is focused again. The plugin answers Reload for the developer as it
## opens, before it is drawn, when no file it lists has an unsaved change in
## the editor, and leaves it to them when one has. Found by what its buttons
## are wired to, not by its words, which are translated.
var _disk_changed: ConfirmationDialog
## Each open scene with unsaved changes whose file also changed, by path: the
## file time the developer has been asked about.
var _asked_about: Dictionary = {}
## Each open script's file time at the last look, by path.
var _script_disk_times: Dictionary = {}
## A save of scenes is under way. Godot's save draws its progress by running
## the main loop, which calls `_process` again from inside the save.
var _saving_scenes := false


func _reload_what_changed_on_disk() -> void:
	if _disk_changed != null:
		return
	_disk_changed = _find_disk_changed_dialog()
	if _disk_changed == null:
		return
	_disk_changed.confirmed.connect(_note_open_scenes_match_disk, CONNECT_DEFERRED)
	_disk_changed.visibility_changed.connect(_on_disk_changed_shown)
	_on_disk_changed_shown()


## The dialog is judged in the call that shows it, not at the next frame: it is
## a window of its own, and its first frame takes long enough (measured 0.6 s)
## that a dialog answered then read as a blank window flashing up on every
## change from outside.
func _on_disk_changed_shown() -> void:
	if not is_instance_valid(_disk_changed) or not _disk_changed.visible:
		return
	var unsaved := _unsaved_work_the_dialog_lists()
	# A script that does not parse is not reloaded for the developer: the
	# dialog stays, with Godot's own choice.
	if unsaved.is_empty() and _unparsed_scripts.is_empty():
		# Deferred out of the show that is still under way; the queue runs it
		# before the frame is drawn.
		_answer_disk_changed_reload.call_deferred()
		return
	# The dialog lists the files and does not say which of them the editor
	# holds unsaved changes to.
	FbCompat.toast(FB_TEXT.DISK_CHANGED_UNSAVED.format({"files": ", ".join(unsaved)}), FbCompat.TOAST_WARNING)


func _answer_disk_changed_reload() -> void:
	if not is_instance_valid(_disk_changed) or not _disk_changed.visible:
		return
	_disk_changed.hide()
	_disk_changed.confirmed.emit()
	_note_open_scenes_match_disk()


func _find_disk_changed_dialog() -> ConfirmationDialog:
	for child in EditorInterface.get_base_control().get_children():
		var dialog := child as ConfirmationDialog
		if dialog == null:
			continue
		for connection: Dictionary in dialog.get_signal_connection_list("custom_action"):
			var callable: Callable = connection["callable"]
			if String(callable.get_method()).ends_with("_resave_externally_modified_scenes"):
				return dialog
	return null


## The files the dialog lists that have a change in the editor Reload from
## disk would drop. The dialog lists each changed scene by its file name, and
## the project settings as project.godot.
func _unsaved_work_the_dialog_lists() -> PackedStringArray:
	var unsaved_names := {}
	for path in FbCompat.unsaved_scenes():
		unsaved_names[String(path).get_file()] = true
	var found := PackedStringArray()
	for tree in _disk_changed.find_children("*", "Tree", true, false):
		var root := (tree as Tree).get_root()
		var item := root.get_first_child() if root != null else null
		while item != null:
			var listed := item.get_text(0)
			if unsaved_names.has(listed):
				found.append(listed)
			elif listed == FbProjectFile.PATH.get_file():
				_project_file.follow()
				if _project_file.editor_copy_is_ahead():
					found.append(listed)
			item = item.get_next()
	return found


## After Reload from disk, by the plugin or by the developer: every scene the
## editor holds matches its file.
func _note_open_scenes_match_disk() -> void:
	for path: String in EditorInterface.get_open_scenes():
		_note_scene_matches_disk(path)


## Godot looks for files changed outside it only when its window is focused
## again (editor_node.cpp:1049-1058), and a scene save writes without looking
## at the file (:2466-2536). So with the developer already in the editor while
## Flockbay wrote a scene, Ctrl+S put the editor's older copy over it and
## nothing said so. Once a second and as a turn ends, each open scene whose
## file is newer than the copy the editor holds is looked at here. One with no
## unsaved change is reloaded. One with an unsaved change is left as it is, and
## the developer is asked, once for each write.
func _reload_scenes_changed_on_disk() -> void:
	var open := EditorInterface.get_open_scenes()
	var unsaved := FbCompat.unsaved_scenes()
	var ask := false
	for path: String in open:
		if path.is_empty() or not FileAccess.file_exists(path):
			continue
		var on_disk := FileAccess.get_modified_time(path)
		if not _scene_disk_times.has(path):
			_scene_disk_times[path] = on_disk
			continue
		if on_disk <= int(_scene_disk_times[path]):
			continue
		if path in unsaved:
			if int(_asked_about.get(path, 0)) != on_disk:
				_asked_about[path] = on_disk
				ask = true
			continue
		_scene_disk_times[path] = on_disk
		_begin_busy("reload")
		EditorInterface.reload_scene_from_path(path)
		_end_busy("reload")
	for known: String in _scene_disk_times.keys():
		if not known in open:
			_scene_disk_times.erase(known)
			_asked_about.erase(known)
	if ask:
		_ask_about_files_changed_on_disk()


## Has Godot look for files changed outside it now, the look it takes when its
## window is focused again: it lists them in its own dialog, which
## `_reload_what_changed_on_disk` then leaves to the developer. The same call
## has the editor scan for changed files, as coming back to it does.
func _ask_about_files_changed_on_disk() -> void:
	get_tree().root.get_child(0).notification(NOTIFICATION_APPLICATION_FOCUS_IN)


## The editor's copy of the scene at `path` matches its file: it was just
## saved or reloaded.
func _note_scene_matches_disk(path: String) -> void:
	if not path.is_empty() and FileAccess.file_exists(path):
		_scene_disk_times[path] = FileAccess.get_modified_time(path)
		_asked_about.erase(path)


## Whether the open scene at `path` has a file newer than the editor's copy.
func _changed_on_disk(path: String) -> bool:
	return _scene_disk_times.has(path) and FileAccess.file_exists(path) \
		and FileAccess.get_modified_time(path) > int(_scene_disk_times[path])


## Godot looks at its open scripts' files when its window is focused again and
## before it saves one (script_editor_plugin.cpp:803-850, 1560, 2422): a script
## with no unsaved change is reloaded, and one with an unsaved change gets
## Godot's own dialog, which nothing here answers. With the developer already
## in the editor while Flockbay writes a script, that look would wait for the
## next focus or save, so it is asked for here whenever an open script's file
## time moves.
func _look_at_scripts_changed_on_disk() -> void:
	var editor := EditorInterface.get_script_editor()
	if editor == null:
		return
	var seen := {}
	var moved := false
	for script: Script in editor.get_open_scripts():
		var path := script.resource_path
		if path.is_empty() or path.contains("::") or not FileAccess.file_exists(path):
			continue
		var on_disk := FileAccess.get_modified_time(path)
		seen[path] = on_disk
		if _script_disk_times.has(path) and int(_script_disk_times[path]) != on_disk:
			moved = true
	_script_disk_times = seen
	if moved:
		# Before the reload: the Script editor's next save of it would send
		# the running game a script it was not built from.
		if _script_sync != null:
			_script_sync.note_outside_change()
		if _scene_sync != null:
			_scene_sync.note_outside_change()
		FbCompat.reload_open_scripts(editor)


## Before the app closes the editor (back to Projects, a new game, quitting
## the app, an update), the open work goes to disk: the scenes the way Play
## saves them, then every other scene that can be saved from its own tab, then
## the open scripts. The app is told what is still unsaved: a scene never
## saved or one whose file changed on disk, which only the developer can
## decide, and any script the script editor could not write. With `quit`, the
## editor ends itself once nothing is left unsaved. With anything left it
## stays open, so a close from the app never drops an edit.
func _save_before_close(quit: bool) -> void:
	_save_unsaved_scenes()
	_save_scenes_left_unsaved()
	var scripts := EditorInterface.get_script_editor()
	if scripts != null and not FbCompat.unsaved_scripts(scripts).is_empty():
		FbCompat.save_all_scripts(scripts)
	var unsaved := Array(FbCompat.unsaved_scenes())
	if scripts != null:
		unsaved.append_array(Array(FbCompat.unsaved_scripts(scripts)))
	if _link != null:
		_link.send_editor("savedBeforeClose", {"unsaved": unsaved})
		_link.flush()
	if quit and unsaved.is_empty():
		_let_go_of_editor_run()
		get_tree().quit()


## The Play save saves only the scene in front while a scene never saved, or
## one changed on disk, is open. Before a close, every other unsaved scene
## that has a file the editor's copy still matches is saved from its own tab,
## and the tab the developer was on is put back.
func _save_scenes_left_unsaved() -> void:
	if _saving_scenes:
		return
	var left: Array[String] = []
	for path: String in FbCompat.unsaved_scenes():
		if not path.is_empty() and not _changed_on_disk(path):
			left.append(path)
	if left.is_empty():
		return
	var front := EditorInterface.get_edited_scene_root()
	var front_index := FbCompat.open_scene_roots().find(front)
	_saving_scenes = true
	_begin_busy("save")
	for path in left:
		EditorInterface.open_scene_from_path(path)
		EditorInterface.save_scene()
	_end_busy("save")
	_saving_scenes = false
	_show_scene_tab(front_index)


## Puts the scene tab at `index` in front, the way clicking it does. A scene
## never saved has no path to open it by, so its tab is chosen instead.
func _show_scene_tab(index: int) -> void:
	if index < 0:
		return
	for found: Node in EditorInterface.get_base_control().find_children("*", "EditorSceneTabs", true, false):
		for bar: Node in found.find_children("*", "TabBar", true, false):
			var tabs := bar as TabBar
			if index < tabs.tab_count and tabs.current_tab != index:
				tabs.current_tab = index
			return


## Play runs the game from its files, so the developer's unsaved edits are
## saved first, as Godot's own Play does. A scene whose file changed since the
## editor last had it is never saved over: with no unsaved change it is
## reloaded, and with one the developer is asked (above) and Play runs the
## file as it is on disk. Godot's save-all saves every unsaved scene and asks
## where to put one that has never been saved, so while either kind is open
## only the scene in front is saved.
func _save_unsaved_scenes() -> void:
	if _saving_scenes:
		return
	_reload_scenes_changed_on_disk()
	var unsaved := FbCompat.unsaved_scenes()
	if unsaved.is_empty():
		return
	var not_for_save_all := "" in unsaved
	for path: String in unsaved:
		if _changed_on_disk(path):
			not_for_save_all = true
	# Godot's save-all also stops the editor's own run
	# (`EditorNode::save_all_scenes`), which is held for the app's run: each
	# scene is saved from its own tab instead.
	if _editor_run_held and not not_for_save_all:
		_save_scenes_left_unsaved()
		return
	_saving_scenes = true
	_begin_busy("save")
	if not_for_save_all:
		var current := EditorInterface.get_edited_scene_root()
		var front := current.scene_file_path if current != null else ""
		if front != "" and front in unsaved and not _changed_on_disk(front):
			EditorInterface.save_scene()
	else:
		EditorInterface.save_all_scenes()
	_end_busy("save")
	_saving_scenes = false


# --- The Game panel: a main screen this plugin adds ---------------------------

func _has_main_screen() -> bool:
	# Asked before _enter_tree. In an editor the app did not launch there is no
	# Game screen at all.
	return _launched_by_app()


func _get_plugin_name() -> String:
	return GAME_SCREEN


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon("Play", "EditorIcons")


func _make_visible(visible: bool) -> void:
	if _panel != null:
		_panel.visible = visible


func _add_game_panel() -> void:
	_panel = Control.new()
	_panel.name = "FlockbayGamePanel"
	# The main screen is a VBoxContainer: the panel fills it by size flags.
	_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bar_height := roundi(GAME_BAR_HEIGHT * EditorInterface.get_editor_scale())
	# The game area's colour under the bar as well, so an empty bar is no strip.
	var background := ColorRect.new()
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_paint_game_background(background)
	# The editor rebuilds its theme when a preset, the accent or the contrast
	# changes, and every Control under its base hears it.
	background.theme_changed.connect(_paint_game_background.bind(background))
	_panel.add_child(background)
	_panel.add_child(_game_bar(bar_height))
	_game_area = Control.new()
	_game_area.name = "GameArea"
	_game_area.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_game_area.offset_top = bar_height
	_panel.add_child(_game_area)
	_output = FbOutputDrawer.new()
	_output.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_output.height_changed.connect(_fit_game_area)
	_output.open_path.connect(_open_output_path)
	_panel.add_child(_output)
	_panel.resized.connect(_fit_game_area)
	# The sentence names Play, so a Play stands right under it while no game
	# runs: the one place a creator presses after reading it.
	var middle := VBoxContainer.new()
	middle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	middle.alignment = BoxContainer.ALIGNMENT_CENTER
	middle.add_theme_constant_override("separation", roundi(8 * EditorInterface.get_editor_scale()))
	_game_area.add_child(middle)
	_game_label = Label.new()
	_game_label.text = FB_TEXT.GAME_PANEL_IDLE
	_game_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_game_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	middle.add_child(_game_label)
	_idle_play_button = Button.new()
	_idle_play_button.text = FB_TEXT.PLAY
	_idle_play_button.icon = EditorInterface.get_editor_theme().get_icon("Play", "EditorIcons")
	_idle_play_button.focus_mode = Control.FOCUS_NONE
	_idle_play_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_idle_play_button.pressed.connect(_ask_to_play.bind("game_bar"))
	middle.add_child(_idle_play_button)
	EditorInterface.get_editor_main_screen().add_child(_panel)
	_make_visible(false)
	_show_game_state()
	get_tree().root.size_changed.connect(_on_window_resized)


## The game's area ends where the Output drawer starts; the app hears the new
## rectangle on the next frame (`_update_game_panel`).
func _fit_game_area() -> void:
	if _panel == null or _output == null:
		return
	var height := _output.height_in(_panel.size.y)
	_output.offset_top = -height
	_output.offset_bottom = 0
	_game_area.offset_bottom = -height


## A `res://path:line` pressed in the Output drawer opens where the chat's own
## links open (chat_dock.gd `open_path`).
func _open_output_path(path: String, line: int) -> void:
	if _chat != null:
		_chat.open_path(path, line)


## A line for the developer in the Game screen's Output, which opens on it, on
## the Game screen: where a view with no bottom panel, and so no toasts, says
## what a press could not do.
func say_in_output(text: String) -> void:
	if _output == null:
		return
	_output.add_note(text)
	_show_screen(GAME_SCREEN)


func _paint_game_background(background: ColorRect) -> void:
	background.color = EditorInterface.get_editor_theme().get_color(GAME_PANEL_COLOR, &"Editor")


## While a game runs: in Simple and Full, Godot's Game view controls first,
## where its own toolbar has them; in Beginner, the next step. Then the bar's
## one status line, then Input Map, Open a second window and Capture as icons,
## and Godot's Embedding Options at its very end. Only Embedding Options while
## no game runs; the bar keeps its height either way, so the game's area never
## moves. In the editor's own look.
func _game_bar(height: int) -> Control:
	var scale := EditorInterface.get_editor_scale()
	var theme := EditorInterface.get_editor_theme()
	var bar := HBoxContainer.new()
	bar.name = "GameBar"
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	bar.offset_bottom = height
	bar.add_theme_constant_override("separation", roundi(4 * scale))
	var lead := Control.new()
	lead.custom_minimum_size = Vector2(4 * scale, 0)
	bar.add_child(lead)
	bar.add_child(_game_view_tools(theme))
	_next_button = Button.new()
	_next_button.focus_mode = Control.FOCUS_NONE
	_next_button.icon = theme.get_icon("ArrowRight", "EditorIcons") if theme.has_icon("ArrowRight", "EditorIcons") else theme.get_icon("Play", "EditorIcons")
	_next_button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_next_button.visible = false
	_next_button.pressed.connect(_on_next_step_pressed)
	bar.add_child(_next_button)
	_status_label = Label.new()
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.clip_text = true
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_label.mouse_filter = Control.MOUSE_FILTER_PASS
	bar.add_child(_status_label)
	_controls_button = Button.new()
	_controls_button.flat = true
	_controls_button.toggle_mode = true
	_controls_button.icon = theme.get_icon("Keyboard", "EditorIcons")
	_controls_button.tooltip_text = "%s: %s" % [FB_TEXT.INPUT_MAP, FB_TEXT.INPUT_MAP_TOOLTIP]
	_controls_button.focus_mode = Control.FOCUS_NONE
	_controls_button.visible = false
	_controls_button.toggled.connect(_on_controls_toggled)
	bar.add_child(_controls_button)
	_second_window_button = Button.new()
	_second_window_button.flat = true
	_second_window_button.icon = theme.get_icon("Window", "EditorIcons")
	_second_window_button.tooltip_text = FB_TEXT.SECOND_WINDOW_TOOLTIP
	_second_window_button.focus_mode = Control.FOCUS_NONE
	_second_window_button.visible = false
	_second_window_button.pressed.connect(_ask_for_second_window)
	bar.add_child(_second_window_button)
	_capture_button = Button.new()
	_capture_button.flat = true
	_capture_button.icon = theme.get_icon("CameraTexture", "EditorIcons") if theme.has_icon("CameraTexture", "EditorIcons") else theme.get_icon("Image", "EditorIcons")
	_capture_button.tooltip_text = FB_TEXT.CAPTURE_TOOLTIP
	_capture_button.focus_mode = Control.FOCUS_NONE
	_capture_button.visible = false
	_capture_button.pressed.connect(_capture_game)
	bar.add_child(_capture_button)
	bar.add_child(_embed_options(theme))
	var trail := Control.new()
	trail.custom_minimum_size = Vector2(4 * scale, 0)
	bar.add_child(trail)
	return bar


## Godot's Game view toolbar as the bar carries it, in its order, icons,
## words, styles and keys (game_view_plugin.cpp `GameView::GameView`):
## Suspend and Next Frame; Input, 2D and 3D; the camera override and its
## options. Hidden until a game runs in a view that has them; off until that
## game is attached to the Debugger.
func _game_view_tools(theme: Theme) -> Control:
	_game_tools = HBoxContainer.new()
	_game_tools.name = "GameViewTools"
	_game_tools.visible = false
	_suspend_button = _game_tool(theme, &"Suspend", FB_TEXT.GAME_SUSPEND_TOOLTIP, &"FlatButton")
	_suspend_button.toggle_mode = true
	_suspend_button.shortcut = FbCompat.shortcut(SUSPEND_GAME_SHORTCUT)
	_suspend_button.toggled.connect(_on_suspend_toggled)
	_next_frame_button = _game_tool(theme, &"NextFrame", FB_TEXT.GAME_NEXT_FRAME, &"FlatButton")
	_next_frame_button.shortcut = FbCompat.shortcut(NEXT_FRAME_SHORTCUT)
	_next_frame_button.pressed.connect(_on_next_frame_pressed)
	_game_tools.add_child(VSeparator.new())
	_node_type_buttons.clear()
	var node_types := [
		[FbDebug.NODE_TYPE_INPUT, &"InputEventJoypadMotion", FB_TEXT.GAME_INPUT, FB_TEXT.GAME_INPUT_TOOLTIP],
		[FbDebug.NODE_TYPE_2D, &"2DNodes", FB_TEXT.GAME2D, FB_TEXT.GAME2D_TOOLTIP],
		[FbDebug.NODE_TYPE_3D, &"Node3D", FB_TEXT.GAME3D, FB_TEXT.GAME3D_TOOLTIP],
	]
	for row: Array in node_types:
		var button := _game_tool(theme, row[1], row[3], &"FlatButtonNoIconTint")
		button.text = row[2]
		button.toggle_mode = true
		button.pressed.connect(_on_node_type_pressed.bind(row[0]))
		_node_type_buttons.append(button)
	_game_tools.add_child(VSeparator.new())
	_camera_override_button = _game_tool(theme, &"Camera", FB_TEXT.GAME_CAMERA_OVERRIDE, &"FlatButton")
	_camera_override_button.toggle_mode = true
	_camera_override_button.toggled.connect(_on_camera_override_toggled)
	_camera_menu = MenuButton.new()
	_camera_menu.flat = false
	_camera_menu.theme_type_variation = &"FlatMenuButton"
	_camera_menu.icon = theme.get_icon(&"GuiTabMenuHl", &"EditorIcons")
	_camera_menu.tooltip_text = FB_TEXT.GAME_CAMERA_OPTIONS
	_camera_menu.focus_mode = Control.FOCUS_NONE
	var camera_options := _camera_menu.get_popup()
	camera_options.add_item(FB_TEXT.GAME_RESET_CAMERA2D, CAMERA_RESET_2D)
	camera_options.add_item(FB_TEXT.GAME_RESET_CAMERA3D, CAMERA_RESET_3D)
	camera_options.id_pressed.connect(_on_camera_option_pressed)
	_game_tools.add_child(_camera_menu)
	_game_tools.add_child(VSeparator.new())
	return _game_tools


## Godot's Embedding Options as its Game view has them (game_view_plugin.cpp
## `embed_options_menu`): Embed Game on Next Play, checked as the project keeps
## it, unchecked opening the next run in a window of its own. In every view,
## running or not: it is about the next Play.
func _embed_options(theme: Theme) -> MenuButton:
	_embed_on_play = bool(EditorInterface.get_editor_settings().get_project_metadata(EMBED_META_SECTION, EMBED_META_KEY, true))
	_embed_menu = MenuButton.new()
	_embed_menu.flat = false
	_embed_menu.theme_type_variation = &"FlatMenuButton"
	_embed_menu.icon = theme.get_icon(&"GuiTabMenuHl", &"EditorIcons")
	_embed_menu.tooltip_text = FB_TEXT.GAME_EMBED_OPTIONS
	_embed_menu.focus_mode = Control.FOCUS_NONE
	var options := _embed_menu.get_popup()
	options.add_check_item(FB_TEXT.GAME_EMBED_ON_NEXT_PLAY, EMBED_ON_PLAY)
	options.set_item_checked(options.get_item_index(EMBED_ON_PLAY), _embed_on_play)
	options.id_pressed.connect(_on_embed_option_pressed)
	return _embed_menu


## The project keeps the choice, and the app hears it before the next Play.
## A game already running stays where it is.
func _on_embed_option_pressed(id: int) -> void:
	if id != EMBED_ON_PLAY:
		return
	_embed_on_play = not _embed_on_play
	EditorInterface.get_editor_settings().set_project_metadata(EMBED_META_SECTION, EMBED_META_KEY, _embed_on_play)
	var options := _embed_menu.get_popup()
	options.set_item_checked(options.get_item_index(EMBED_ON_PLAY), _embed_on_play)
	if _link != null:
		_link.send_editor("uiPressed", {"control": "game_bar_embed_on_play_%s" % ("on" if _embed_on_play else "off")})
	_update_game_panel()


func _game_tool(theme: Theme, icon: StringName, tooltip: String, variation: StringName) -> Button:
	var button := Button.new()
	button.theme_type_variation = variation
	button.icon = theme.get_icon(icon, &"EditorIcons")
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	_game_tools.add_child(button)
	return button


## The Game view controls as this run has them: shown while a game runs in a
## view that has them, off while it is not attached to the Debugger, Next
## Frame only while the game is suspended and the camera's options only while
## its override is on, as in Godot's Game view.
func _show_game_tools() -> void:
	if _game_tools == null:
		return
	_game_tools.visible = _game_running and _view != null and _view.has_game_tools()
	var off := not _game_attached
	_suspend_button.disabled = off
	_suspend_button.set_pressed_no_signal(_game_suspended)
	_next_frame_button.disabled = off or not _game_suspended
	for node_type in _node_type_buttons.size():
		_node_type_buttons[node_type].disabled = off
		_node_type_buttons[node_type].set_pressed_no_signal(node_type == _game_node_type)
	_camera_override_button.disabled = off
	_camera_override_button.set_pressed_no_signal(_game_camera_override)
	_camera_menu.disabled = off
	var camera_options := _camera_menu.get_popup()
	for index in camera_options.item_count:
		camera_options.set_item_disabled(index, off or not _game_camera_override)


## A run starts, or ends, as Godot's runner starts one: running, the game
## taking input, on its own camera, and not attached until the Debugger says.
func _forget_game_tools() -> void:
	_game_suspended = false
	_game_node_type = FbDebug.NODE_TYPE_INPUT
	_game_camera_override = false
	_game_attached = false
	_next_game_tools_check_msec = 0


## A view without the Game view controls hands the running game back as a run
## starts, so nothing it cannot show is left on: game input, running, its own
## camera.
func _let_go_of_game_tools() -> void:
	if _game_node_type != FbDebug.NODE_TYPE_INPUT:
		_send_game_view("set_game_node_type", [FbDebug.NODE_TYPE_INPUT])
	if _game_camera_override:
		_send_game_view("set_game_camera_override", [false])
	if _game_suspended:
		_send_game_view("set_game_suspended", [false])
	_game_suspended = false
	_game_node_type = FbDebug.NODE_TYPE_INPUT
	_game_camera_override = false


## While a game runs, whether it is attached to the Debugger, which the Game
## view controls go through.
func _watch_game_attached() -> void:
	if not _game_running or _game_tools == null:
		return
	var now := Time.get_ticks_msec()
	if now < _next_game_tools_check_msec:
		return
	_next_game_tools_check_msec = now + GAME_TOOLS_CHECK_MSEC
	var debugger: Object = _agent.debugger() if _agent != null else null
	var attached := debugger != null and bool(debugger.call("game_attached"))
	if attached != _game_attached:
		_game_attached = attached
		_show_game_tools()


## Sends one of the Game view controls to the attached game (agent/debug.gd
## `method`), counted as `game_bar_<control>` when a press sent it. A game no
## longer attached turns the controls off, and the press changes nothing.
func _send_game_view(method: String, args: Array, control := "") -> bool:
	var debugger: Object = _agent.debugger() if _agent != null else null
	if debugger == null or not bool(debugger.callv(method, args)):
		_game_attached = false
		return false
	if control != "" and _link != null:
		_link.send_editor("uiPressed", {"control": "game_bar_" + control})
	return true


func _on_suspend_toggled(pressed: bool) -> void:
	if _send_game_view("set_game_suspended", [pressed], "suspend"):
		_game_suspended = pressed
	_show_game_tools()


func _on_next_frame_pressed() -> void:
	_send_game_view("game_next_frame", [], "next_frame")
	_show_game_tools()


func _on_node_type_pressed(node_type: int) -> void:
	if _send_game_view("set_game_node_type", [node_type], "node_type_%d" % node_type):
		_game_node_type = node_type
	_show_game_tools()


func _on_camera_override_toggled(pressed: bool) -> void:
	if _send_game_view("set_game_camera_override", [pressed], "camera_override"):
		_game_camera_override = pressed
	_show_game_tools()


func _on_camera_option_pressed(id: int) -> void:
	_send_game_view("reset_game_camera", [id == CAMERA_RESET_3D], "reset_camera")
	_show_game_tools()


## The Game screen as the app last said. While a game runs: the bar's next
## step, status line and tools. While one starts, from a press here or the
## app's word, the middle says what the start waits on and Play is away.
## Otherwise Play in the middle, off and saying why while the line to the app
## is down, and a start's words nothing replaced go back to the screen's own.
func _show_game_state() -> void:
	if _idle_play_button == null:
		return
	var starting := not _game_running and (_starting or _start_line != "")
	if not _game_running and _start_line != "":
		_say_starting(_start_line)
	elif not starting and not _game_running and _game_label_starting:
		_say_in_middle(FB_TEXT.GAME_PANEL_IDLE)
	_idle_play_button.visible = not _game_running and not starting
	_idle_play_button.disabled = _link_down
	_idle_play_button.tooltip_text = FB_TEXT.LINK_DOWN if _link_down else _with_shortcut(FB_TEXT.PLAY_TOOLTIP, FB_TEXT.PLAY_SHORTCUT)
	_second_window_button.visible = _game_running
	if _capture_button != null:
		_capture_button.visible = _game_running
	_controls_button.visible = _game_running and not _controls.is_empty()
	if _output != null and _view != null:
		_output.set_debugger_shown(not FbDebug.BOTTOM_PANEL in _view.hidden_chrome())
	_show_game_tools()
	_show_next()


## A tooltip that names its control's shortcut, as the app's tooltips do:
## "Stop the game (F8)".
static func _with_shortcut(label: String, keys: String) -> String:
	return "%s (%s)" % [label, keys]


## Play, and where it was pressed: `game_bar` for the Game screen's buttons
## (the bar's, and the one under the idle sentence), `key` for F5 and the
## editor's run shortcuts, nothing for the editor's other roads to its runner.
## The app counts which Play was used. `scene`, a `res://` path, runs that
## scene in place of the main scene (Run Current Scene, Run Specific Scene, an
## add-on's own run). `main_scene`, a
## `res://` path, is set as the main scene before the game runs. `user_data`
## `EDITOR_USER_DATA` runs the game on this editor's `user://`. The bar reads
## Starting from the press until the app answers; a press while it does is the
## same Play, already on its way, and this ask is dropped. A Play the line
## cannot carry is said in the Game screen, and the line is called down.
## Answers whether this ask went to the app.
func _ask_to_play(surface := "", scene := "", main_scene := "", user_data := "") -> bool:
	if _starting:
		return false
	var ask := {}
	if surface != "":
		ask["surface"] = surface
	if scene != "":
		ask["scene"] = scene
	if main_scene != "":
		ask["mainScene"] = main_scene
	if user_data != "":
		ask["userData"] = user_data
	if _link == null or not _link.send_editor("play", ask):
		_set_link_down(true)
		_say_in_game_screen(FB_TEXT.LINK_DOWN)
		return false
	var now := Time.get_ticks_msec()
	_starting = true
	_starting_since_msec = now
	_starting_frame_msec = now
	_starting_busy_msec = 0
	_starting_was_busy = _busy != null and _busy.is_busy()
	if _output != null:
		_output.begin_run()
	_say_starting(FB_TEXT.STARTING_LINE)
	_show_game_state()
	return true


## Godot's own question when Run Project has no main scene to run, asked the
## way Godot's editor asks it (`EditorNode::ensure_main_scene`), with its two
## buttons, and the file dialog its Select opens.
var _main_scene_dialog: ConfirmationDialog = null
var _main_scene_select_current: Button = null
var _main_scene_picker: EditorFileDialog = null


## The app's answer to a Play that had no main scene to run, as Godot's editor
## answers Run Project there: its words, read off the project settings the way
## Godot reads them, in a dialog over the editor. Select picks any scene in a
## file dialog; Select Current takes the scene open in the editor, and is off
## while no saved scene is open. The picked scene is set as the main scene and
## played: the app writes the setting, so the press is a Play that names the
## scene to set. When the editor reads a main scene it would run, the Game
## screen's words stand alone.
func _ask_for_main_scene() -> void:
	var main := str(ProjectSettings.get_setting("application/run/main_scene", "")).strip_edges()
	var text := FB_TEXT.MAIN_SCENE_UNSET
	if main != "" and not ResourceLoader.exists(main):
		text = FB_TEXT.MAIN_SCENE_MISSING.format({"scene": main})
	elif main != "" and not ResourceLoader.exists(main, "PackedScene"):
		text = FB_TEXT.MAIN_SCENE_NOT_SCENE.format({"scene": main})
	elif main != "":
		return
	if _main_scene_dialog == null:
		_main_scene_dialog = ConfirmationDialog.new()
		_main_scene_dialog.ok_button_text = FB_TEXT.MAIN_SCENE_SELECT
		_main_scene_dialog.confirmed.connect(_pick_main_scene)
		_main_scene_select_current = _main_scene_dialog.add_button(FB_TEXT.MAIN_SCENE_SELECT_CURRENT, true, "select_current")
		_main_scene_dialog.custom_action.connect(_on_main_scene_action)
		EditorInterface.get_base_control().add_child(_main_scene_dialog)
	_main_scene_dialog.dialog_text = text
	var current := _edited_scene_path()
	_main_scene_select_current.disabled = current == ""
	_main_scene_dialog.popup_centered()
	if current != "":
		_main_scene_select_current.grab_focus()


## Select: a file dialog over the project's scenes, opened on the scene in the
## editor, as Godot's "Pick a Main Scene" is.
func _pick_main_scene() -> void:
	if _main_scene_picker == null:
		_main_scene_picker = FbCompat.new_editor_file_dialog()
		_main_scene_picker.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_main_scene_picker.access = EditorFileDialog.ACCESS_RESOURCES
		_main_scene_picker.title = FB_TEXT.MAIN_SCENE_PICK_TITLE
		_main_scene_picker.file_selected.connect(_set_main_scene_and_play)
		EditorInterface.get_base_control().add_child(_main_scene_picker)
	_main_scene_picker.clear_filters()
	for extension in ResourceLoader.get_recognized_extensions_for_type("PackedScene"):
		_main_scene_picker.add_filter("*." + extension, extension.to_upper())
	var current := _edited_scene_path()
	if current != "":
		_main_scene_picker.current_path = current
	FbCompat.popup_file_dialog(_main_scene_picker)


func _on_main_scene_action(action: StringName) -> void:
	if action != &"select_current":
		return
	var current := _edited_scene_path()
	if current == "":
		return
	_main_scene_dialog.hide()
	_set_main_scene_and_play(current)


func _set_main_scene_and_play(scene: String) -> void:
	if scene != "":
		_ask_to_play("", "", scene)


func _ask_to_stop() -> void:
	if _link == null or not _link.send_editor("stop", {}):
		_set_link_down(true)
		return
	# A start the developer stopped is not waited on, and nor is the editor's
	# run held for it.
	if _starting and not _held_run_started:
		_let_go_of_editor_run()
	_end_starting()


## The app answered the Play (or the developer stopped it): the bar is the
## game's own again.
func _end_starting() -> void:
	if not _starting:
		return
	_starting = false
	_show_game_state()


## Puts `text` in the Game screen's own words under the bar, and shows that
## screen: what a Play pressed anywhere has to say is said where it plays.
func _say_in_game_screen(text: String) -> void:
	_say_in_middle(text)
	_show_screen(GAME_SCREEN)


## The Game screen's own words under the bar, until a start or a game
## replaces them.
func _say_in_middle(text: String) -> void:
	_game_label_starting = false
	if _game_label != null:
		_game_label.text = text


## What a start waits on, in the middle of the Game screen, until the game
## covers it or the start ends.
func _say_starting(text: String) -> void:
	_game_label_starting = true
	if _game_label != null:
		_game_label.text = text


## Every frame while a Play is starting: past `START_LIMIT_MSEC` of waiting
## that was not the editor's own work, the bar is Play again and the Game
## screen says the app never answered.
func _watch_the_start() -> void:
	if not _starting:
		return
	var now := Time.get_ticks_msec()
	var busy := _busy != null and _busy.is_busy()
	if busy or _starting_was_busy:
		_starting_busy_msec += now - _starting_frame_msec
	_starting_was_busy = busy
	_starting_frame_msec = now
	# While the Play waits on the editor's own work, the Game screen says what
	# it is, with its clock: "Waiting for Godot · importing 13 files … · 0:42".
	var waiting := _busy.line() if busy else ""
	_say_starting(waiting if waiting != "" else FB_TEXT.STARTING_LINE)
	if now - _starting_since_msec - _starting_busy_msec < START_LIMIT_MSEC:
		return
	print("flockbay_editor: a Play got no answer from the app in %d s" % int(START_LIMIT_MSEC / 1000.0))
	_starting = false
	_let_go_of_editor_run()
	_say_in_middle(FB_TEXT.START_TIMEOUT.format({"seconds": int(START_LIMIT_MSEC / 1000.0)}))
	_show_game_state()


# --- The line to the app, as the editor shows it ------------------------------

## Whether the line is down, read every frame: it was open and closed (the
## app quit, or crashed), or it has not opened since the editor started. It is
## up again the frame it opens; app_link.gd reconnects every 2 s on its own.
func _watch_app_line() -> void:
	var open := _link.is_open()
	if open:
		_link_ever_open = true
	var down := _link_down
	if open:
		down = false
	elif _link_was_open or (not _link_ever_open and Time.get_ticks_msec() >= _link_grace_until_msec):
		down = true
	_link_was_open = open
	if down != _link_down:
		_set_link_down(down)


func _set_link_down(down: bool) -> void:
	if down == _link_down:
		return
	_link_down = down
	print("flockbay_editor: the line to the app is %s" % ("down" if down else "back"))
	if _link_chip != null:
		_link_chip.visible = down
	if down:
		# The app can no longer say a turn or a game ended: its answer to the
		# hello once the line opens again says whether a turn is running.
		_turn_running = false
		# Synchronize Script Changes keeps its hold: a running game may still
		# be behind its scripts, and the hello's answer says again whether a
		# turn runs.
		# The app can no longer say the game started, nor why it did not,
		# nor when a run the editor's own run is held for ends.
		_let_go_of_editor_run()
		if _starting or _start_line != "":
			_starting = false
			_start_line = ""
			_say_in_middle(FB_TEXT.LINK_DOWN)
	elif _game_label != null and _game_label.text == FB_TEXT.LINK_DOWN:
		_say_in_middle(FB_TEXT.GAME_PANEL_IDLE)
	_show_game_state()


## "Disconnected from Flockbay" with Godot's warning icon, in the editor's title
## bar beside the view switch, so it is in sight on every screen of every view.
## Hidden while the line is up.
func _add_link_chip() -> void:
	var editor_theme := EditorInterface.get_editor_theme()
	var chip := HBoxContainer.new()
	chip.name = "FlockbayLinkChip"
	chip.tooltip_text = FB_TEXT.LINK_CHIP_TOOLTIP
	chip.mouse_filter = Control.MOUSE_FILTER_STOP
	chip.add_theme_constant_override(&"separation", roundi(4 * EditorInterface.get_editor_scale()))
	var icon := TextureRect.new()
	icon.texture = editor_theme.get_icon(&"StatusWarning", &"EditorIcons")
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(icon)
	var label := Label.new()
	label.text = FB_TEXT.LINK_CHIP
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_color_override(&"font_color", editor_theme.get_color(&"warning_color", &"Editor"))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(label)
	chip.visible = false
	add_control_to_container(CONTAINER_TOOLBAR, chip)
	_link_chip = chip


func _ask_for_second_window() -> void:
	if _link != null:
		_link.send_editor("secondWindow", {})


## Capture: the chat freezes the game, takes its frame and opens it over the
## composer to ring and point at; the chat takes the keyboard for it.
func _capture_game() -> void:
	if _chat != null and _chat.post_command("captureGame", true):
		_focus_chat()


## While a game runs in a view whose bar has it (hosted_view.gd
## `has_next_step_on_bar`): the next step's button when there is one, except
## while the change it sent builds, when the status line says so instead.
## Nothing of it before the app has named a chat.
func _show_next() -> void:
	if _next_button == null:
		return
	var offered := _game_running and _next_chat_id != "" and _view != null and _view.has_next_step_on_bar()
	_next_button.visible = offered and not _next_working and _next_step != ""
	_show_status()
	if _next_step == "":
		return
	var shown := _next_step
	if shown.length() > NEXT_STEP_MAX_CHARS:
		shown = shown.left(NEXT_STEP_MAX_CHARS - 1).strip_edges() + "…"
	_next_button.text = FB_TEXT.NEXT_STEP.format({"step": shown})
	_next_button.tooltip_text = FB_TEXT.NEXT_STEP_TOOLTIP.format({"step": _next_step})


func _on_next_step_pressed() -> void:
	_send_next_step(_next_step, "plan")


## Sends the turn to the dock's chat. The working line stands until the app
## says otherwise.
func _send_next_step(text: String, kind: String) -> bool:
	var said := text.strip_edges()
	if said == "" or _link == null or _next_chat_id == "":
		return false
	var sent := _link.send_editor("nextStep", {
		"chatId": _next_chat_id,
		"text": said,
		"kind": kind,
		"source": _next_source,
	})
	if sent:
		_next_working = true
		_show_next()
	return sent


## A game started: its controls, read fresh, and shown across the bar until
## someone presses something in it, on the first run of this project and on
## the first run after a build that changed them.
func _show_controls_for_new_run() -> void:
	if _controls_button == null:
		return
	_controls = _game_controls()
	_controls_asked = false
	# Set here as well as where the bar is drawn, which runs before this run's
	# controls are read.
	_controls_button.visible = _game_running and not _controls.is_empty()
	var editor_settings := EditorInterface.get_editor_settings()
	var taught: Variant = editor_settings.get_project_metadata(CONTROLS_META_SECTION, CONTROLS_META_KEY, "")
	_controls_taught = not (taught is String and taught == "\n".join(_controls))
	_show_status()


## The game heard its first press: the controls fold into their button, here
## and on every later run of this project until they change.
func _fold_controls() -> void:
	EditorInterface.get_editor_settings().set_project_metadata(CONTROLS_META_SECTION, CONTROLS_META_KEY, "\n".join(_controls))
	_controls_taught = false
	_show_status()


## The Input Map button: pressed, the controls lead the status line; released,
## they leave it, a run's teaching included.
func _on_controls_toggled(pressed: bool) -> void:
	_controls_asked = pressed
	if not pressed:
		_controls_taught = false
	_show_status()


## The bar's one line while a game runs, the first that applies: Flockbay
## building the change the bar sent, the controls the developer asked for, the
## run older than the scene, the app's notes on the run (its latest line, then
## what Godot skipped, joined as the controls are and each on its own line on
## hover), the controls a run teaches. The Input Map button stands pressed
## while the controls are it.
func _show_status() -> void:
	if _status_label == null:
		return
	var controls := "  ·  ".join(_controls)
	var notes := PackedStringArray()
	for note: String in [_bar_note, _bar_skipped]:
		if note != "":
			notes.append(note)
	var text := ""
	var tooltip := ""
	if not _game_running:
		text = ""
	elif _next_chat_id != "" and _next_working:
		text = FB_TEXT.NEXT_WORKING
	elif _controls_asked and controls != "":
		text = controls
	elif _game_stale:
		text = FB_TEXT.GAME_STALE
	elif not notes.is_empty():
		text = "  ·  ".join(notes)
		tooltip = "\n".join(notes)
	elif _controls_taught and controls != "":
		text = controls
	var showing_controls := text != "" and text == controls
	_status_label.text = text
	if showing_controls:
		_status_label.tooltip_text = "\n".join(_controls)
	else:
		_status_label.tooltip_text = tooltip if tooltip != "" else text
	if _controls_button != null:
		_controls_button.set_pressed_no_signal(showing_controls)


## The game's own controls: each action in the project's [input] section with
## the bindings a person can press, in the file's own order, as
## "action_name: binding / binding", the action named as the Input Map names
## it. Read from project.godot on disk, which is
## what the game runs with; an action with no binding is left out.
func _game_controls() -> PackedStringArray:
	var lines := PackedStringArray()
	var config := ConfigFile.new()
	if config.load("res://project.godot") != OK or not config.has_section("input"):
		return lines
	for action in config.get_section_keys("input"):
		var value: Variant = config.get_value("input", action)
		if not (value is Dictionary):
			continue
		var names := PackedStringArray()
		var events: Variant = (value as Dictionary).get("events", [])
		if not (events is Array):
			continue
		for event in events:
			var name := _binding_name(event)
			if name != "" and not names.has(name):
				names.append(name)
		if not names.is_empty():
			lines.append("%s: %s" % [action, " / ".join(names)])
	return lines


## One binding as a person reads it: the key on this keyboard's layout with its
## modifiers, the mouse button, or the pad button or axis. Empty for anything
## nobody presses.
func _binding_name(event: Variant) -> String:
	if event is InputEventKey:
		var key := event as InputEventKey
		var code: Key = key.keycode
		if key.physical_keycode != KEY_NONE:
			code = DisplayServer.keyboard_get_keycode_from_physical(key.physical_keycode)
		if code == KEY_NONE:
			code = key.key_label
		if code == KEY_NONE:
			return ""
		var full: int = code | key.get_modifiers_mask()
		return OS.get_keycode_string(full as Key)
	if event is InputEventMouseButton or event is InputEventJoypadButton or event is InputEventJoypadMotion:
		return (event as InputEvent).as_text()
	return ""


## Tells the app where the game goes: the rectangle below the Game screen's
## bar in the editor window's client area (physical pixels — the editor scales
## its theme, not its content), the same corner on the screen in the editor's
## own screen space (on macOS the game is placed from the window's position
## plus the panel's), whether it is showing -- not while the editor window
## is minimized, where the panel is still "in the tree" -- and whether the next
## run goes there at all (Embed Game on Next Play). Sent when any of it
## changes, the editor window moving included, and again after every
## (re)connect.
func _update_game_panel() -> void:
	if _panel == null or _game_area == null or _link == null or not _link.is_open():
		return
	var area := _game_area.get_global_rect()
	var rect := Rect2i(roundi(area.position.x), roundi(area.position.y), roundi(area.size.x), roundi(area.size.y))
	var corner := DisplayServer.window_get_position() + rect.position
	var showing := _panel.is_visible_in_tree() \
		and DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_MINIMIZED
	if _panel_sent and rect == _sent_rect and showing == _sent_visible and corner == _sent_corner \
			and _embed_on_play == _sent_embed:
		return
	var sent := _link.send_editor("gamePanel", {
		"x": rect.position.x,
		"y": rect.position.y,
		"width": rect.size.x,
		"height": rect.size.y,
		"visible": showing,
		"screenX": corner.x,
		"screenY": corner.y,
		"embed": _embed_on_play,
	})
	if sent:
		_panel_sent = true
		_sent_rect = rect
		_sent_visible = showing
		_sent_corner = corner
		_sent_embed = _embed_on_play


func _on_window_resized() -> void:
	# Containers re-sort after this signal; compare once they have.
	_update_game_panel.call_deferred()
	# A wider window gives the chat back the width it gave up, a narrower one
	# takes what the docks need (dock_layout.gd `fit_chat`).
	if _dock_layout != null:
		_dock_layout.refit_chat()


## The screen in front, said to the chat's page, whose band shows where the
## creator is.
func _on_main_screen_changed(screen_name: String) -> void:
	_screen = screen_name
	if _chat != null:
		_chat.post_screen(screen_name)


## The developer dragged the chat to `width`: this view keeps it, for the next
## editor too.
func _on_chat_width_chosen(width: float) -> void:
	if not FbHostedView.store_chat_width(_view.name, width):
		print("flockbay_editor: the chat's width could not be kept for the next editor")


## The chat's band lights Reload while the running game is older than the
## scene, and only then.
func _tell_the_chat_the_run_is_stale() -> void:
	if _chat != null:
		_chat.post_game_stale(_game_running and _game_stale)


## The chat's page on a start the app is making: what it waits on, or "" once
## it is not starting. A Play pressed here has its answer, so its own wait
## stops.
func _on_game_starting_said(line: String) -> void:
	_start_line = line
	if line != "":
		_starting = false
	_show_game_state()


## Another of the editor's pages (Publishing Tools') asks for a screen, as the
## chat does.
func show_screen(screen: String) -> void:
	_show_screen(screen)


func _show_screen(screen: String) -> void:
	if screen != GAME_SCREEN:
		EditorInterface.set_main_screen_editor(screen)
		return
	# set_main_screen_editor("Game") matches Godot's own Game button first —
	# it comes before any plugin's — and, that button being hidden by the
	# feature profile, returns without selecting anything
	# (editor_main_screen.cpp:157-181). This plugin's Game button is pressed instead.
	var button := _find_game_button()
	if button == null:
		print("flockbay_editor: no Game button in this editor")
		return
	button.pressed.emit()


## Flockbay's Game screen stands where Godot's own would in the row of
## screens: 2D, 3D, Script, Game, Asset Store. The editor adds a plugin's
## screen after its own, and its own Game is put away in every view, so the
## button is moved to that one's place. The row's order is only how it is
## drawn: the editor keeps its screens in a list of its own
## (editor_main_screen.cpp:262-290).
func _place_game_button() -> void:
	var ours := _find_game_button()
	if ours == null:
		return
	var row := ours.get_parent()
	# The editor names each button after its screen. Ours came second and was
	# given another name, so the one named Game is Godot's.
	var godots := row.get_node_or_null(GAME_SCREEN) as Button
	if godots == null or godots == ours or ours.get_index() < godots.get_index():
		return
	row.move_child(ours, godots.get_index())


func _find_game_button() -> Button:
	if is_instance_valid(_game_button):
		return _game_button
	var found: Button = null
	for node in EditorInterface.get_base_control().find_children("*", "Button", true, false):
		var button := node as Button
		if button.theme_type_variation == &"MainScreenButton" and button.text == GAME_SCREEN:
			# The last one: a plugin's screen button follows the editor's own.
			found = button
	_game_button = found
	return found


# --- The view: how much of Godot's own editor stays ------------------------------

## The view in hand: one of `FbHostedView.NAMES`.
func view_name() -> String:
	return _view.name if _view != null else FbHostedView.DEFAULT


## Whether the view in hand shows the tabs of the open scenes.
func has_scene_tabs() -> bool:
	return _view != null and _view.has_scene_tabs()


## Opens a scene of the game in front, on the screen it is built in.
func open_scene(path: String) -> void:
	EditorInterface.open_scene_from_path(path)
	_show_scene_screen.call_deferred()


## Whether the editor has its Script editor in the view in hand.
func has_script_editor() -> bool:
	return _view != null and _view.keeps("script")


## Changes the view while the editor is open and keeps the choice for the next
## editor this install opens. Everything a view puts away or brings back
## changes here, in this frame: the feature profile, the view's editor
## settings and the frame's hidden parts. The docks are Godot's in both views.
func set_view(view_name_wanted: String) -> void:
	if not _active or not view_name_wanted in FbHostedView.NAMES or view_name_wanted == _view.name:
		return
	if not FbHostedView.store(view_name_wanted):
		print("flockbay_editor: the view could not be kept for the next editor")
	var closed_docks := _closes_docks()
	_view = FbHostedView.new(view_name_wanted)
	# Full makes the chat a dock like any; the other views put it back in its
	# column on the next frames (`_keep_chat_dock_open`).
	if _dock != null:
		_dock.set_free(_view.chat_docks_like_any())
		_chat_home_attempts = 0
		if _view.chat_docks_like_any():
			_show_chat_tabs()
	if _dock_layout != null:
		_dock_layout.set_chat_width(_view.chat_width(), _view.chat_least_width())
	_apply_feature_profile()
	_apply_settings()
	_show_chrome_the_view_keeps()
	_keep_chrome_hidden()
	if not _view.has_scene_tabs():
		_put_the_main_scene_in_front()
	if _closes_docks():
		_docks_due_back = false
		_close_every_other_dock()
		_find_dock_slots()
	elif closed_docks:
		_stop_closing_docks()
		if _layout_restored_at_msec != 0:
			_bring_docks_back()
		else:
			_docks_due_back = true
	_keep_screens_the_view_shows()
	if not _docks_due_back:
		_note_whose_layout()
	_show_view_in_switch()
	# The Game screen's bar follows the view: Godot's Game view controls in
	# Simple and Full, the next step in Beginner.
	if not _view.has_game_tools():
		_let_go_of_game_tools()
	_show_game_state()
	print("flockbay_editor: view %s" % _view.name)


## A view without scene tabs has no way back from another open scene, so a
## switch to it puts the game's main scene in front. The other scenes stay
## open, behind it.
func _put_the_main_scene_in_front() -> void:
	var main := _resource_path(str(ProjectSettings.get_setting("application/run/main_scene", "")))
	var root := EditorInterface.get_edited_scene_root()
	if main.is_empty() or not FileAccess.file_exists(main):
		return
	if root != null and root.scene_file_path == main:
		return
	EditorInterface.open_scene_from_path(main)


## The switch sits at the right end of the editor's title bar, which both
## views show, on every screen.
func _add_view_switch() -> void:
	_view_switch = OptionButton.new()
	_view_switch.name = "FlockbayViewSwitch"
	_view_switch.flat = true
	_view_switch.focus_mode = Control.FOCUS_NONE
	var details := PackedStringArray([FB_TEXT.VIEW_SWITCH_TOOLTIP])
	for view_named in FbHostedView.NAMES:
		details.append(FbHostedView.detail_of(view_named))
	_view_switch.tooltip_text = "\n".join(details)
	for index in FbHostedView.NAMES.size():
		_view_switch.add_item(FbHostedView.title_of(FbHostedView.NAMES[index]), index)
	_view_switch.item_selected.connect(_on_view_picked)
	add_control_to_container(CONTAINER_TOOLBAR, _view_switch)
	_show_view_in_switch()


func _on_view_picked(index: int) -> void:
	if index >= 0 and index < FbHostedView.NAMES.size():
		set_view(FbHostedView.NAMES[index])
		# The app counts the switch, so whether developers leave Simple is a
		# number and not a guess.
		if _link != null:
			_link.send_editor("viewChanged", {"view": FbHostedView.NAMES[index]})


func _show_view_in_switch() -> void:
	if _view_switch != null:
		_view_switch.select(FbHostedView.NAMES.find(_view.name))


## The editor's window is Godot's, so its icon is Godot's until
## DisplayServer.set_icon replaces it on the window itself.
func _apply_window_icon() -> void:
	var path := ProjectSettings.globalize_path((get_script() as Script).resource_path.get_base_dir().path_join(MARK))
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		print("flockbay_editor: no window icon at %s" % path)
		return
	DisplayServer.set_icon(image)


## The view's feature profile, written where the editor keeps its own and
## selected. A profile already written and selected is left alone.
func _apply_feature_profile() -> void:
	var profile := _view.profile_name()
	var text := _view.profile_text()
	var path := EditorInterface.get_editor_paths().get_config_dir().path_join("feature_profiles/%s.profile" % profile)
	var folder := path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(folder)
	if not DirAccess.dir_exists_absolute(folder):
		print("flockbay_editor: cannot create %s" % folder)
		return
	var rewritten := false
	if FileAccess.get_file_as_string(path) != text:
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			print("flockbay_editor: cannot write %s (%s)" % [path, error_string(FileAccess.get_open_error())])
			return
		file.store_string(text)
		file.close()
		rewritten = true
	if rewritten or EditorInterface.get_current_feature_profile() != profile:
		# 4.7 sets a profile by selecting it in its manager's list, and that
		# list is read from disk at startup and whenever a profile is set — so
		# a profile written after startup is not in it, and setting it by name
		# applies an empty one (editor_feature_profile.cpp:901-931, and the
		# FIXME there). Setting "" first re-reads the folder; the second call
		# then loads this file.
		EditorInterface.set_current_feature_profile("")
		EditorInterface.set_current_feature_profile(profile)


## The developer's own Godot's settings, as Import from Godot sends them
## (commands_reveal.rs `import_own_godot_settings`): each value as its `.tres`
## text, read back with `str_to_var`, and the shortcuts as Godot keeps them. A
## shortcut takes the events the developer bound on the shortcut this editor
## already has, so Godot keeps it as a change from its default and saves it.
## The editor is told its settings changed, so the theme, fonts and Script
## editor follow now, and the settings the app depends on are put back over
## anything the import touched (`SETTINGS_EVERY_LAUNCH`). Kept for the next
## editor as Godot keeps any change.
func _import_editor_settings(body: Dictionary) -> void:
	var settings := EditorInterface.get_editor_settings()
	var applied := 0
	var given: Variant = body.get("settings")
	if given is Dictionary:
		for key: Variant in given:
			var value: Variant = str_to_var(str((given as Dictionary)[key]))
			if value == null:
				continue
			settings.set_setting(str(key), value)
			applied += 1
	var shortcuts: Variant = str_to_var(_text(body.get("shortcuts"))) if _text(body.get("shortcuts")) != "" else null
	if shortcuts is Array:
		for entry: Variant in shortcuts:
			if not (entry is Dictionary):
				continue
			var shortcut_name := str((entry as Dictionary).get("name", ""))
			var events: Variant = (entry as Dictionary).get("shortcuts")
			if shortcut_name == "" or not (events is Array) or not settings.has_shortcut(shortcut_name):
				continue
			var made: Array = []
			for data: Variant in events:
				var event := _input_event_of(data)
				if event != null:
					made.append(event)
			settings.get_shortcut(shortcut_name).events = made
			applied += 1
	if applied > 0:
		get_tree().root.get_child(0).propagate_notification(EditorSettings.NOTIFICATION_EDITOR_SETTINGS_CHANGED)
	_apply_settings()
	print("flockbay_editor: %d editor settings imported from your own Godot" % applied)


## An input event from its properties, as the import sends a shortcut's
## (`{"__class": "InputEventKey", "keycode": 83, ...}`); null for anything that
## is not an input event.
static func _input_event_of(data: Variant) -> InputEvent:
	if not (data is Dictionary):
		return null
	var class_named := str((data as Dictionary).get("__class", ""))
	if not ClassDB.class_exists(class_named) or not ClassDB.is_parent_class(class_named, "InputEvent"):
		return null
	var event := ClassDB.instantiate(class_named) as InputEvent
	for key: Variant in data:
		var property := str(key)
		if property == "__class" or property == "script" or property.begins_with("resource_"):
			continue
		event.set(property, (data as Dictionary)[key])
	return event


## The developer's own Godot settings the app left as this editor started,
## taken in as Import from Godot takes them, once: the file goes when read.
func _import_seeded_settings() -> void:
	var version := Engine.get_version_info()
	var path := EditorInterface.get_editor_paths().get_config_dir().path_join(
			OWN_SETTINGS_SEED_FILE % [int(version["major"]), int(version["minor"])])
	if not FileAccess.file_exists(path):
		return
	var body: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	DirAccess.remove_absolute(path)
	if body is Dictionary:
		_import_editor_settings(body)


## Puts the developer's own APPDATA and LOCALAPPDATA back in this editor's
## environment, from FLOCKBAY_REAL_* (native/editor_host.rs
## `editor_host_environment`), so every process it starts from here inherits
## them: the external script editor opens on its own profile, `dotnet build`
## reads the developer's NuGet config, Blender its own preferences. Godot read
## its own settings, data and cache folders from the hosted values as it
## started (EditorPaths), and keeps them. `user://` follows APPDATA on every
## call, so from here it is the developer's own data folder, the one every
## Play opens. The startup lock Godot wrote in the hosted one is noted first,
## for `_on_scan_finished` to remove.
func _hand_over_the_developers_environment() -> void:
	if OS.get_environment("FLOCKBAY_REAL_APPDATA") == "":
		return
	_hosted_lock = OS.get_user_data_dir().path_join(".recovery_mode_lock")
	for key: String in ["APPDATA", "LOCALAPPDATA"]:
		var own := OS.get_environment("FLOCKBAY_REAL_" + key)
		if own == "":
			continue
		_hosted_environment[key] = OS.get_environment(key)
		OS.set_environment(key, own)


func _apply_settings() -> void:
	var settings := EditorInterface.get_editor_settings()
	var written := EditorInterface.get_editor_paths().get_config_dir().path_join(SETTINGS_WRITTEN_FILE)
	var first := not FileAccess.file_exists(written)
	var wanted := {}
	for key: String in SETTINGS:
		if first or key in SETTINGS_EVERY_LAUNCH:
			wanted[key] = SETTINGS[key]
	wanted.merge(_view.settings(), true)
	if first:
		var marker := FileAccess.open(written, FileAccess.WRITE)
		if marker != null:
			marker.close()
	var changed := false
	for key: String in wanted:
		if not settings.has_setting(key):
			print("flockbay_editor: no editor setting %s in this editor" % key)
			continue
		var want: Variant = wanted[key]
		var have: Variant = settings.get_setting(key)
		if typeof(have) != typeof(want) or have != want:
			settings.set_setting(key, want)
			changed = true
	if changed:
		# set_setting stores the value; the editor applies it only on
		# NOTIFICATION_EDITOR_SETTINGS_CHANGED, which the settings dialog sends
		# through notify_changes() -- not bound for scripts in 4.7
		# (editor_settings.cpp:2348, 2396-2422). Without it the unfocused scan
		# timer, started at launch from the saved value, keeps running.
		get_tree().root.get_child(0).propagate_notification(EditorSettings.NOTIFICATION_EDITOR_SETTINGS_CHANGED)


## Finds the parts of the editor's frame a view can hide, and hides the ones
## the view in hand does.
func _find_chrome() -> void:
	for cls in FbHostedView.CHROME:
		_find_chrome_part(cls)
	_keep_chrome_hidden()
	_put_away_the_distraction_free_button()


func _find_chrome_part(cls: String) -> void:
	var found := EditorInterface.get_base_control().find_children("*", cls, true, false)
	if found.is_empty():
		# A Godot upgrade moved it; the editor still works.
		print("flockbay_editor: no %s in this editor" % cls)
		return
	var node := found[0] as Control
	if node == null:
		print("flockbay_editor: %s is not a Control in this editor" % cls)
		return
	_chrome[cls] = node


## Distraction-free mode hides every dock, the chat's included, so it stays
## off (`_process`), and the button for it, beside the scene tabs, is put
## away: on screen it would be a button that does nothing. Found by the
## editor shortcut it carries.
func _put_away_the_distraction_free_button() -> void:
	var shortcut := FbCompat.shortcut(DISTRACTION_FREE_SHORTCUT)
	if shortcut == null:
		return
	for node in EditorInterface.get_base_control().find_children("*", "Button", true, false):
		var button := node as Button
		if button.shortcut == shortcut:
			_distraction_free_button = button
			button.visible = false
			return
	print("flockbay_editor: no distraction-free button in this editor")


## The editor shows some of these again on its own — the bottom panel whenever
## its dock layout updates — so they are put back every frame. A part the
## editor freed and built again (the main menu, when a setting of it changes)
## is looked for once more, once.
func _keep_chrome_hidden() -> void:
	for cls in _view.hidden_chrome():
		var hidden: Variant = _chrome.get(cls)
		if _chrome.has(cls) and not is_instance_valid(hidden):
			_chrome.erase(cls)
			_find_chrome_part(cls)
			hidden = _chrome.get(cls)
		if not is_instance_valid(hidden):
			continue
		# The top row carries "Disconnected from Flockbay", in sight on every
		# screen: a view that puts the row away shows it while the line is down.
		if cls == FbHostedView.TITLE_BAR and _link_down:
			(hidden as Control).visible = true
		elif (hidden as Control).visible:
			(hidden as Control).visible = false


## A part the view in hand does not hide is shown again: the view before may
## have hidden it.
func _show_chrome_the_view_keeps() -> void:
	var hidden := _view.hidden_chrome()
	for cls: String in _chrome:
		var part: Variant = _chrome[cls]
		if not cls in hidden and is_instance_valid(part):
			(part as Control).visible = true


## Outside Full the chat dock is reopened if anything closed it, and put back
## in the editor's leftmost column when it is not docked there: a switch from
## Full, or a project whose layout was saved in Full with the chat floating or
## moved. In Full it is the developer's to close, move and float, as any of
## Godot's docks, and Focus Chat brings it back (`_focus_chat`).
func _keep_chat_dock_open() -> void:
	if _dock == null or _view.chat_docks_like_any():
		return
	_dock.open()
	var now := Time.get_ticks_msec()
	# Looked at once the editor has restored the project's saved layout, which
	# is what can float or move it.
	if _layout_restored_at_msec == 0 or now < _next_chat_home_check_msec:
		return
	_next_chat_home_check_msec = now + CHAT_COLUMN_CHECK_MSEC
	if _dock_layout.chat_in_its_column():
		_chat_home_attempts = 0
		return
	if _chat_home_attempts >= CHAT_HOME_ATTEMPTS:
		if _chat_home_attempts == CHAT_HOME_ATTEMPTS:
			_chat_home_attempts += 1
			print("flockbay_editor: the chat is still out of its column after %d moves; it is left where it is" % CHAT_HOME_ATTEMPTS)
		return
	_chat_home_attempts += 1
	print("flockbay_editor: the chat goes back to its column")
	# Taken out and added again, the dock opens in its default slot, the
	# leftmost column, docked: a floating one's window closes on the way.
	call(&"remove_dock", _dock)
	call(&"add_dock", _dock)
	_dock_layout.refit_chat()


## In Full, the chat on screen where the developer keeps it before it takes
## the keyboard: a closed chat opens where it last was, one behind another
## dock's tab comes to the front and a floating one's window comes forward, as
## Editor > Editor Docks does. While the chat is in Flockbay's window the
## dock only says where it is, and stays as it is.
func _focus_chat() -> void:
	if _dock == null:
		return
	if not _dock.is_away() and not _dock.is_visible_in_tree():
		_dock.make_visible()
	if not _dock.is_away() and _dock.get_window() != get_window():
		_dock.get_window().grab_focus()
	_dock.focus_chat_when_shown()


## Puts Godot's docks back beside the chat in a project whose saved layout
## has them closed (saved by the old Simple view), as Godot lays them out,
## folded where the window is too narrow for that (dock_layout.gd).
func _bring_docks_back() -> void:
	_stop_closing_docks()
	if _dock_layout != null:
		_dock_layout.bring_back(_own_layout())


## In a view that closes them (Beginner): closes every dock that is not the
## chat, and closes it again whenever the editor reopens one: `opened` covers
## focus_dock (editor_dock_manager.cpp:718-729); open_dock and make_visible do
## not emit it, so every frame the dock slots are looked at too. An open dock
## is always a child of a slot, a DockTabContainer, the bottom panel included,
## so that is a few dozen nodes, where a walk of the whole editor is about
## 21,000 nodes and about 8 ms.
func _keep_other_docks_closed() -> void:
	if not _closes_docks():
		return
	if _dock_slots.is_empty():
		if Time.get_ticks_msec() >= _next_full_dock_sweep_msec:
			_next_full_dock_sweep_msec = Time.get_ticks_msec() + FULL_DOCK_SWEEP_MSEC
			_close_every_other_dock()
		return
	for slot: Variant in _dock_slots:
		if not is_instance_valid(slot):
			_find_dock_slots()
			return
		for child in (slot as Node).get_children():
			if child.is_class("EditorDock"):
				_close_dock(child as Control)


func _close_every_other_dock() -> void:
	for node in EditorInterface.get_base_control().find_children("*", "EditorDock", true, false):
		_close_dock(node as Control)


## An EditorDock (Godot 4.6), reached by name: its type is not there to name
## before 4.6, where no dock is closed.
func _close_dock(dock: Control) -> void:
	if dock == null or dock == _dock:
		return
	var close := Callable(dock, &"close")
	if not dock.is_connected(&"opened", close):
		dock.connect(&"opened", close, CONNECT_DEFERRED)
		_watched_docks.append(dock)
	close.call()


func _find_dock_slots() -> void:
	_dock_slots = EditorInterface.get_base_control().find_children("*", "DockTabContainer", true, false)
	if _dock_slots.is_empty():
		print("flockbay_editor: no DockTabContainer in this editor; looking through every dock twice a second instead")


## The docks a view closed stay as the editor has them from here on: none is
## closed again when the editor opens it.
func _stop_closing_docks() -> void:
	for watched: Variant in _watched_docks:
		if is_instance_valid(watched):
			var dock: Control = watched
			var close := Callable(dock, &"close")
			if dock.is_connected(&"opened", close):
				dock.disconnect(&"opened", close)
	_watched_docks.clear()
	_dock_slots.clear()


## Hides the buttons in the editor's row of screens that the view does not
## show (hosted_view.gd `shows_screen`), and shows again the ones it hid that
## the view shows now. A screen a plugin adds later is caught on the next
## frame. The editor selects a screen by itself too (3D when a scene opens, 2D
## for a 2D one): a hidden screen that comes to the front gives way to Game.
func _keep_screens_the_view_shows() -> void:
	if _view == null or (not _view.closes_other_docks() and _hidden_screen_buttons.is_empty()):
		return
	var hidden_in_front := false
	for node in _screen_buttons():
		var button := node as Button
		var shown := _view.shows_screen(button.text, FLOCKBAY_SCREENS)
		if not shown and button.visible:
			button.visible = false
			if not button in _hidden_screen_buttons:
				_hidden_screen_buttons.append(button)
		elif shown and button in _hidden_screen_buttons:
			button.visible = true
			_hidden_screen_buttons.erase(button)
		if not shown and button.button_pressed:
			hidden_in_front = true
	if hidden_in_front:
		_show_screen(GAME_SCREEN)


func _show_hidden_screen_buttons() -> void:
	for node: Variant in _hidden_screen_buttons:
		if is_instance_valid(node):
			(node as Button).visible = true
	_hidden_screen_buttons.clear()


## The editor's screen buttons, kept between frames: the row is a few
## buttons, the whole editor about 21,000 nodes. Found again when one is gone
## or a plugin added one.
var _screen_button_cache: Array = []
var _screen_button_row: Node = null
var _next_screen_sweep_msec := 0


func _screen_buttons() -> Array:
	if _screen_button_row != null and is_instance_valid(_screen_button_row):
		var in_row: Array = []
		for child in _screen_button_row.get_children():
			if child is Button and (child as Button).theme_type_variation == &"MainScreenButton":
				in_row.append(child)
		if in_row == _screen_button_cache:
			return _screen_button_cache
	# A walk of the whole editor, at most twice a second.
	var now := Time.get_ticks_msec()
	if now < _next_screen_sweep_msec:
		return _screen_button_cache
	_next_screen_sweep_msec = now + FULL_DOCK_SWEEP_MSEC
	_screen_button_cache.clear()
	_screen_button_row = null
	for node in EditorInterface.get_base_control().find_children("*", "Button", true, false):
		if (node as Button).theme_type_variation == &"MainScreenButton":
			_screen_button_cache.append(node)
			_screen_button_row = node.get_parent()
	return _screen_button_cache


## The chat's slot shows no tab bar in Beginner and Simple: no other dock is
## kept in it (dock_layout.gd), so a tab would name the one thing there. The
## dock manager turns the bar back on after layout changes. In Full the slot
## shows its tabs as Godot's do: the chat's tab is how it is moved, floated
## and closed (`_show_chat_tabs`).
func _keep_chat_tabs_hidden() -> void:
	if _dock == null or _view.chat_docks_like_any():
		return
	var tabs := _dock.get_parent() as TabContainer
	if tabs != null and tabs.tabs_visible:
		tabs.tabs_visible = false


func _show_chat_tabs() -> void:
	var tabs := _dock.get_parent() as TabContainer if _dock != null else null
	if tabs != null:
		tabs.tabs_visible = true


## In Simple, every CHAT_COLUMN_CHECK_MSEC, moves any dock out of the chat's column
## (dock_layout.gd `keep_chat_column`). Until a moment after the editor's first
## scan, when Godot restores the project's saved layout, a dock there came from
## that layout.
func _keep_chat_column() -> void:
	var now := Time.get_ticks_msec()
	# A view that closes every other dock keeps the column the chat's itself;
	# in Full the chat is a dock like any and has no column of its own.
	if _dock == null or now < _next_chat_column_check_msec or _view.closes_other_docks() or _view.chat_docks_like_any():
		return
	_next_chat_column_check_msec = now + CHAT_COLUMN_CHECK_MSEC
	var opening := _layout_restored_at_msec == 0 or now - _layout_restored_at_msec < LAYOUT_RESTORE_MSEC
	_dock_layout.keep_chat_column(opening)


## Loads the WebView extension (`WEBVIEW_DESCRIPTOR`) where the chat can be
## docked: from Godot 4.6, its descriptor's minimum, which is EditorDock's.
## A project an earlier add-on opened may have it in its extension list still,
## loaded as the editor started.
func _load_webview() -> void:
	if not ClassDB.class_exists(&"EditorDock"):
		return
	var path := (get_script() as Script).resource_path.get_base_dir().path_join(WEBVIEW_DESCRIPTOR)
	if GDExtensionManager.is_extension_loaded(path):
		return
	var status := GDExtensionManager.load_extension(path)
	if status != GDExtensionManager.LOAD_STATUS_OK and status != GDExtensionManager.LOAD_STATUS_ALREADY_LOADED:
		print("flockbay_editor: the WebView extension did not load (status %d); the chat stays in Flockbay's window" % status)


## Whether this editor can dock the chat: Godot 4.6's EditorDock to hold it,
## and the WebView extension's view to show its page in.
static func _can_dock_the_chat() -> bool:
	return ClassDB.class_exists(&"EditorDock") and ClassDB.class_exists(&"WebView")


## Whether the view closes every dock but the chat in this editor. Only where
## the chat is docked: without the dock, every view keeps Godot's own layout.
func _closes_docks() -> bool:
	return _dock != null and _view != null and _view.closes_other_docks()


## The chat: in a dock where the editor can dock it, else in Flockbay's window
## for the whole session, said to through the app (chat_away.gd).
func _add_chat_dock() -> void:
	main_screen_changed.connect(_on_main_screen_changed)
	var folder := (get_script() as Script).resource_path.get_base_dir()
	var dock_script: GDScript = load(folder.path_join(CHAT_DOCK_SCRIPT)) if _can_dock_the_chat() else null
	if dock_script == null or not dock_script.can_instantiate():
		print("flockbay_editor: Godot %s cannot dock the chat; it stays in Flockbay's window" % Engine.get_version_info()["string"])
		var away := FbChatAway.new()
		away.screen_asked.connect(_show_screen)
		away.game_starting_said.connect(_on_game_starting_said)
		away.editor_keyboard_asked.connect(_give_keyboard_to_editor)
		away.send_while_away = _send_page_message
		_chat = away
		_watch_selection()
		return
	_dock = dock_script.new()
	_chat = _dock
	_dock.name = "FlockbayChatDock"
	_dock.setup(_port, _token, _chat_id, _webview_data_dir, _debug_port)
	_dock.chat_failed.connect(_on_chat_failed)
	_dock.webview_process_failed.connect(_on_chat_webview_process_failed)
	_dock.page_loaded.connect(_on_chat_page_loaded)
	_dock.page_on_screen.connect(_on_chat_page_on_screen)
	_dock.screen_asked.connect(_show_screen)
	_dock.game_starting_said.connect(_on_game_starting_said)
	_dock.editor_keyboard_asked.connect(_give_keyboard_to_editor)
	_dock.set_least_width(_view.chat_width())
	_dock.set_free(_view.chat_docks_like_any())
	_dock.send_while_away = _send_page_message
	call(&"add_dock", _dock)
	_watch_selection()
	_dock_layout = (load(folder.path_join(DOCK_LAYOUT_SCRIPT)) as GDScript).new()
	_dock_layout.setup(_dock)
	_dock_layout.chat_width_chosen.connect(_on_chat_width_chosen)
	_dock_layout.set_chat_width(_view.chat_width(), _view.chat_least_width())
	_keep_own_layout()
	if _view.closes_other_docks():
		_close_every_other_dock()
		_find_dock_slots()
		_note_whose_layout()
	elif not FileAccess.file_exists(DOCKS_KEPT_FILE):
		# The layout the editor is about to restore for this project was saved
		# by a view that closes the docks (Beginner, or the old Simple). The
		# editor restores it when its first scan ends (editor_node.cpp:1502-1512),
		# after its plugins load, so the docks come back once that scan has
		# landed.
		_docks_due_back = true


## The chat hears what is selected in the editor as it changes, and Ask
## Flockbay in the Scene dock's and the Script editor's right-click menus
## sends it there and gives the chat the keyboard.
func _watch_selection() -> void:
	_selection = FbEditorSelection.new()
	_selection.name = "FlockbaySelection"
	add_child(_selection)
	_selection.changed.connect(func(selection: Variant) -> void:
		if _chat != null:
			_chat.post_selection(selection))
	if not ClassDB.class_exists(&"EditorContextMenuPlugin"):
		return
	var ask_menu := load((get_script() as Script).resource_path.get_base_dir().path_join(ASK_MENU_SCRIPT)) as GDScript
	for slot_name in [&"CONTEXT_SLOT_SCENE_TREE", &"CONTEXT_SLOT_SCRIPT_EDITOR_CODE"]:
		var menu: Object = ask_menu.new()
		menu.connect(&"asked", _ask_about_selection)
		call(&"add_context_menu_plugin", ClassDB.class_get_integer_constant(&"EditorContextMenuPlugin", slot_name), menu)
		_ask_menus.append(menu)


func _ask_about_selection() -> void:
	if _chat == null:
		return
	_chat.post_selection(FbEditorSelection.current())
	_focus_chat()
	_chat.post_command("focusComposer", true)


## The editor saves the dock layout with the project, and a view that closes
## the docks saves every one of them closed. The mark is there while the saved
## layout is the developer's own arrangement, and away while it is such a
## view's, so a view that keeps the docks knows to open them once.
func _note_whose_layout() -> void:
	_mark_layout_kept(not _closes_docks())


func _mark_layout_kept(kept: bool) -> void:
	if kept == FileAccess.file_exists(DOCKS_KEPT_FILE):
		return
	if not kept:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(DOCKS_KEPT_FILE))
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DOCKS_KEPT_FILE.get_base_dir()))
	var file := FileAccess.open(DOCKS_KEPT_FILE, FileAccess.WRITE)
	if file == null:
		print("flockbay_editor: cannot write %s (%s)" % [DOCKS_KEPT_FILE, error_string(FileAccess.get_open_error())])
		return
	file.close()


## The layout the editor saves for this project (`.godot/editor`), as it is on
## disk now; empty when it has saved none.
static func _saved_layout() -> ConfigFile:
	var layout := ConfigFile.new()
	layout.load(_saved_layout_path())
	return layout


static func _saved_layout_path() -> String:
	return EditorInterface.get_editor_paths().get_project_settings_dir().path_join("editor_layout.cfg")


static func _dock_sections(layout: ConfigFile) -> PackedStringArray:
	var sections := PackedStringArray()
	for section in layout.get_sections():
		if section == LAYOUT_DOCKS or section.begins_with(LAYOUT_DOCKS + "/"):
			sections.append(section)
	return sections


## Whether `layout`'s docks are the developer's: a view that closes the docks
## saves every dock beside the view but the chat closed. The bottom panel's
## are not counted: the ones Godot shows only where they apply (TileMap,
## Search Results) are never listed closed. No saved docks at all is Godot's
## default, which is the developer's too; so is a layout from an editor that
## keeps no closed docks (before 4.6), where nothing is ever closed.
func _is_own_layout(layout: ConfigFile) -> bool:
	if not layout.has_section_key(LAYOUT_DOCKS, "dock_closed"):
		return true
	var closed: Array = layout.get_value(LAYOUT_DOCKS, "dock_closed", [])
	var chat: String = str(_dock.get("title")) if _dock != null else ""
	# A slot's docks are saved under `dock_<slot + 1>`; EditorDock is Godot 4.6's.
	var bottom := "dock_%d" % (ClassDB.class_get_integer_constant(&"EditorDock", &"DOCK_SLOT_BOTTOM") + 1)
	for key in layout.get_section_keys(LAYOUT_DOCKS):
		if not key.begins_with("dock_") or not key.trim_prefix("dock_").is_valid_int() or key == bottom:
			continue
		for dock_name in str(layout.get_value(LAYOUT_DOCKS, key, "")).split(",", false):
			if dock_name != chat and not dock_name in closed:
				return true
	return false


## Keeps the saved layout's docks as the developer's own while they are
## (DOCKS_OWN_FILE), taken afresh at every open, so what they change in
## Standard, Full or their own Godot is what comes back. A layout a closing
## view saved is not taken: the one kept before it stays.
func _keep_own_layout() -> void:
	var layout := _saved_layout()
	if not _is_own_layout(layout):
		return
	var own := ConfigFile.new()
	for section in _dock_sections(layout):
		for key in layout.get_section_keys(section):
			own.set_value(section, key, layout.get_value(section, key))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DOCKS_OWN_FILE.get_base_dir()))
	if own.save(DOCKS_OWN_FILE) != OK:
		print("flockbay_editor: the project's own dock layout could not be kept; Standard and Full open Godot's")


## The developer's own docks as last kept, or null when none were.
func _own_layout() -> ConfigFile:
	var own := ConfigFile.new()
	return own if own.load(DOCKS_OWN_FILE) == OK else null


## As the editor exits: a layout a closing view saved gets the developer's own
## docks back, so their own Godot, and Standard and Full here, open with them.
## The editor saves its layout before its plugins leave (`_exit_editor`), so
## this is the last write. With nothing kept, the docks go back to Godot's.
func _put_back_own_layout() -> void:
	if _dock == null:
		return
	var layout := _saved_layout()
	if _is_own_layout(layout):
		return
	for section in _dock_sections(layout):
		layout.erase_section(section)
	var own := _own_layout()
	if own != null:
		for section in own.get_sections():
			for key in own.get_section_keys(section):
				layout.set_value(section, key, own.get_value(section, key))
	if layout.save(_saved_layout_path()) != OK:
		print("flockbay_editor: the project's own dock layout could not be put back")
		return
	_mark_layout_kept(true)


# --- The line to the app -------------------------------------------------------

func _start_app_link() -> void:
	_agent = FbAgent.new(self)
	_link = FbAppLink.new(_port, _token, _chat_id)
	_link.received.connect(_on_app_message)
	_link.opened.connect(_on_link_opened)
	_busy = FbBusy.new(self)
	EditorInterface.get_resource_filesystem().sources_changed.connect(_on_scan_finished)
	_link_grace_until_msec = Time.get_ticks_msec() + LINK_OPEN_GRACE_MSEC
	_link.poll()


func _on_link_opened() -> void:
	_panel_sent = false
	_send_chat_failures()
	_send_chat_page_loaded()
	_send_script_sync()
	_send_scene_sync()
	if _busy != null:
		_busy.resend()


## Work of this plugin's own that holds the editor's main thread is said to
## the app before it starts and when it ends (`busy.gd`).
func _begin_busy(what: String) -> void:
	if _busy != null:
		_busy.begin(what)


func _end_busy(what: String) -> void:
	if _busy != null:
		_busy.end(what)


func _on_chat_failed(code: String) -> void:
	_chat_failures_unsent.append({"code": code})
	_send_chat_failures()


func _on_chat_webview_process_failed(kind: int, reason: int, exit_code: int) -> void:
	var body := {"kind": kind}
	if reason >= 0:
		body["reason"] = reason
	if exit_code >= 0:
		body["exitCode"] = exit_code
	_webview_failures_unsent.append(body)
	_send_chat_failures()


func _on_chat_page_loaded(ms: int) -> void:
	_chat_loaded_ms_unsent = ms
	_send_chat_page_loaded()


func _on_chat_page_on_screen(ms: int) -> void:
	_chat_on_screen_ms_unsent = ms
	_send_chat_page_loaded()


## `chatLoaded {ms, shownMs}` once, while the line takes it, when the chat's
## page has both loaded and been put on screen: the app keeps its own window
## showing the chat until then.
func _send_chat_page_loaded() -> void:
	if _chat_loaded_ms_unsent < 0 or _chat_on_screen_ms_unsent < 0 or _link == null:
		return
	if _link.send_editor("chatLoaded", {"ms": _chat_loaded_ms_unsent, "shownMs": _chat_on_screen_ms_unsent}):
		_chat_loaded_ms_unsent = -1
		_chat_on_screen_ms_unsent = -1


## `chatFailed {code}` for each failure the app has not heard, then
## `webviewFailed {kind, reason, exitCode}` for each WebView2 process failure,
## then `scriptSyncHoldFailed {why}` for each reason the script-sync hold
## failed, `scriptPushed` for each script sent to a running game, then
## `sceneSyncHoldFailed {why}` and `sceneEditWithheld` the same way for scene
## sync, while the line takes them.
func _send_chat_failures() -> void:
	while not _chat_failures_unsent.is_empty():
		if _link == null or not _link.send_editor("chatFailed", _chat_failures_unsent[0]):
			return
		_chat_failures_unsent.remove_at(0)
	while not _webview_failures_unsent.is_empty():
		if _link == null or not _link.send_editor("webviewFailed", _webview_failures_unsent[0]):
			return
		_webview_failures_unsent.remove_at(0)
	while not _script_sync_failures_unsent.is_empty():
		if _link == null or not _link.send_editor("scriptSyncHoldFailed", {"why": _script_sync_failures_unsent[0]}):
			return
		_script_sync_failures_unsent.remove_at(0)
	while _script_pushes_unsent > 0:
		if _link == null or not _link.send_editor("scriptPushed", {}):
			return
		_script_pushes_unsent -= 1
	while not _scene_sync_failures_unsent.is_empty():
		if _link == null or not _link.send_editor("sceneSyncHoldFailed", {"why": _scene_sync_failures_unsent[0]}):
			return
		_scene_sync_failures_unsent.remove_at(0)
	while _scene_edits_withheld_unsent > 0:
		if _link == null or not _link.send_editor("sceneEditWithheld", {}):
			return
		_scene_edits_withheld_unsent -= 1


func _on_scene_sync_hold_failed(why: String) -> void:
	_scene_sync_failures_unsent.append(why)
	_send_chat_failures()


func _on_scene_edit_withheld() -> void:
	_scene_edits_withheld_unsent += 1
	_send_chat_failures()


## Whether Synchronize Scene Changes is held off and whether it is on, said
## as `_send_script_sync` says the script item.
func _send_scene_sync() -> void:
	if _link != null and _scene_sync != null:
		_link.send_editor("sceneSync", {"held": _scene_sync.is_held(), "on": _scene_sync.is_on()})


func _on_script_sync_hold_failed(why: String) -> void:
	_script_sync_failures_unsent.append(why)
	_send_chat_failures()


func _on_script_pushed() -> void:
	_script_pushes_unsent += 1
	_send_chat_failures()


## Whether Synchronize Script Changes is held off and whether it is on, as the
## app reads them beside a crash of the game. Dropped while the line is down:
## it is said again when the line opens.
func _send_script_sync() -> void:
	if _link != null and _script_sync != null:
		_link.send_editor("scriptSync", {"held": _script_sync.is_held(), "on": _script_sync.is_on()})


## The editor saved a resource. A script it saved is no change from outside,
## and with Synchronize Script Changes on it goes to the running game.
func _on_resource_saved(resource: Resource) -> void:
	if resource is Script and FileAccess.file_exists(resource.resource_path):
		_script_disk_times[resource.resource_path] = FileAccess.get_modified_time(resource.resource_path)
	if _script_sync != null:
		_script_sync.note_saved(resource)


## The editor found files changed on disk by something other than itself.
func _on_resources_reload(paths: PackedStringArray) -> void:
	for path in paths:
		if path.get_extension() in ["gd", "cs"]:
			_script_sync.note_outside_change()
			if _scene_sync != null:
				_scene_sync.note_outside_change()
			return


## What the editor says to its chat while the chat is in Flockbay's window:
## `pageMessage` with the JSON text the dock would have posted into its page,
## which the app says on the window's page, and `front` for a message whose
## next step is in the chat, which brings that window forward.
func _send_page_message(message: String, front: bool) -> bool:
	return _link != null and _link.send_editor("pageMessage", {"message": message, "front": front})


func _on_app_message(what: String, body: Dictionary) -> void:
	match what:
		"focusChat":
			if _dock != null:
				_focus_chat()
		"chatHost":
			# Where the chat is: this editor's dock, or Flockbay's window.
			if _dock != null:
				_dock.set_away(_text(body.get("host")) == "window")
		"windowMessage":
			# Flockbay's window, holding the chat, says what the dock's page
			# says over its IPC.
			if _chat != null:
				_chat.take_window_message(_text(body.get("message")))
		"worldChanged":
			var unparsed: Variant = body.get("unparsed")
			_unparsed_scripts = PackedStringArray(unparsed as Array) if unparsed is Array else PackedStringArray()
			if _unparsed_scripts.is_empty():
				_reload_scenes_changed_on_disk()
				_look_at_scripts_changed_on_disk()
				# A turn is over, so nothing is writing the game any more, and
				# the files its shell added (a downloaded model, a new scene)
				# are read now rather than when the creator next comes back to
				# the editor.
				if not TURN_SCAN in _scan_waiting:
					_scan_waiting.append(TURN_SCAN)
			app_message.emit(what, body)
		"scan":
			if bool(body.get("play", false)):
				_unparsed_scripts = PackedStringArray()
			_scan_waiting.append(_json_id(body.get("id")))
		"reloadScenes":
			# Play. A scene with the creator's unsaved edits is saved, not
			# reloaded out from under them; the rest reload as they always have.
			var paths: Variant = body.get("paths")
			if paths is Array:
				var edited := FbCompat.unsaved_scenes()
				_save_unsaved_scenes()
				var unsaved := FbCompat.unsaved_scenes()
				_begin_busy("reload")
				for path in EditorInterface.get_open_scenes():
					if path in paths and not path in edited and not path in unsaved:
						EditorInterface.reload_scene_from_path(path)
						_note_scene_matches_disk(path)
				_end_busy("reload")
		"showScreen":
			_show_screen(_text(body.get("name")))
		"gameNote":
			# A Play with nothing to run: the Game screen says why, where it was
			# pressed, until a game starts. With `bar`, a line about the game that
			# is running, beside Stop, until it ends.
			if bool(body.get("bar", false)):
				if bool(body.get("skipped", false)):
					_bar_skipped = _text(body.get("text"))
				else:
					_bar_note = _text(body.get("text"))
				_show_status()
			else:
				# The answer to a Play that is starting: why it did not, and
				# what Godot printed on the way, in Output as Godot's runner
				# would have it.
				_print_failed_start(_text(body.get("text")), body.get("output", []))
				if _output != null:
					_output.add_failed_start(_text(body.get("text")), body.get("output", []))
				_let_go_of_editor_run()
				_start_line = ""
				_say_in_middle(_text(body.get("text")))
				_end_starting()
				_show_game_state()
				# Run Project on a game with no main scene to run.
				if bool(body.get("mainScene", false)):
					_ask_for_main_scene()
			_show_screen(GAME_SCREEN)
		"gameStarted":
			# A Play the editor did not ask for (the chat's, an agent's) clears
			# the last run's lines here; either way a session the Debugger
			# added for this run is heard.
			if _output != null:
				if not _starting:
					_output.begin_run()
				_output.hear_sessions()
			_game_running = true
			_held_run_started = _editor_run_held
			# What Godot skipped in this run is said after it starts.
			_bar_skipped = ""
			_starting = false
			_start_line = ""
			# A game in a window of its own leaves this screen empty under the
			# bar, and "Press Play" would read as nothing running.
			_say_in_middle(FB_TEXT.GAME_PANEL_IDLE if bool(body.get("inEditor", true)) else FB_TEXT.GAME_PANEL_OWN_WINDOW)
			_game_stale = false
			_tell_the_chat_the_run_is_stale()
			_forget_game_tools()
			_show_game_state()
			_show_controls_for_new_run()
			app_message.emit(what, body)
		"gameInput":
			# A person pressed something in the running game.
			_fold_controls()
		"gameNext":
			# What comes next for the running game, from the dock.
			_next_chat_id = _text(body.get("chatId"))
			_next_step = _text(body.get("step"))
			_next_source = _text(body.get("source"))
			_next_working = bool(body.get("working", false))
			_show_next()
		"gameEnded":
			_game_running = false
			if _output != null:
				_output.end_run()
			# A game ended before the held run's started is the one that run
			# replaced.
			if _held_run_started:
				_let_go_of_editor_run()
			_game_stale = false
			_tell_the_chat_the_run_is_stale()
			_bar_note = ""
			_bar_skipped = ""
			_controls_taught = false
			_controls_asked = false
			_forget_game_tools()
			_show_game_state()
			# Quit in the game, or Stop anywhere: back to where the scene is
			# built. From the 2D or 3D screen the creator stays where they are.
			if _panel != null and _panel.is_visible_in_tree():
				_show_scene_screen()
			app_message.emit(what, body)
		"gameStale":
			_game_stale = bool(body.get("stale", false))
			_tell_the_chat_the_run_is_stale()
			_show_game_state()
		"importEditorSettings":
			# Settings › Developer's Import from Godot: the developer's own Godot's look, Script editor and shortcuts.
			_import_editor_settings(body)
		"setView":
			# The app's Settings chose Simple or Full: the same switch as the
			# title bar's, kept for the next editor too.
			set_view(_text(body.get("view")))
		"quit":
			# Never a bare quit: that keeps the open scripts and drops every
			# unsaved scene.
			_save_before_close(true)
		"saveBeforeClose":
			_save_before_close(bool(body.get("quit", false)))
		"agentRequest":
			_agent_asked_at_msec = Time.get_ticks_msec()
			_keep_the_pace()
			if _agent != null:
				_agent.answer(body)
		"turn":
			# Whether a turn is running on this game: said as one starts, as it
			# ends, and on every hello.
			_turn_running = bool(body.get("running", false))
			if _script_sync != null:
				_script_sync.set_turn(_turn_running)
			if _scene_sync != null:
				_scene_sync.set_turn(_turn_running)
		"agentPolicy":
			if _agent != null:
				_agent.receive_policy(body)
		"projectSettingsChanged":
			# The app wrote project.godot: it is read now, not at the next look.
			_project_file.follow()
		"openExportDialog":
			# Ship › Export's Godot Export dialog: Godot's own Project › Export….
			FbProjectMenu.open_export_dialog()
		"enablePlugin":
			_switch_plugin(_json_id(body.get("id")), _text(body.get("path")), bool(body.get("on", true)))
		_:
			app_message.emit(what, body)


## Switches a plugin the app installed on or off, as Project Settings >
## Plugins does: its _enable_plugin or _disable_plugin runs and
## editor_plugins/enabled is saved, with no restart. For a switch on, the app
## has the files scanned first; two frames more let the script classes the
## scan found register before the plugin's script is parsed. What Godot
## printed while it switched goes back word for word, and the answer says
## whether Godot holds the plugin enabled.
func _switch_plugin(id: Variant, path: String, on: bool) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	# Logger is Godot 4.5's: before it, the plugin's lines stay in Output only.
	var logger: Object = null
	var logger_script: Variant = load((get_script() as Script).resource_path.get_base_dir().path_join("plugin_errors.gd")) if ClassDB.class_exists(&"Logger") else null
	if logger_script is Script and (logger_script as Script).can_instantiate():
		logger = (logger_script as Script).new()
		OS.call(&"add_logger", logger)
	EditorInterface.set_plugin_enabled(path, on)
	var enabled := EditorInterface.is_plugin_enabled(path)
	var errors: PackedStringArray = []
	if logger != null:
		OS.call(&"remove_logger", logger)
		errors = logger.get("lines")
	# What the plugin added (autoloads, input actions) is on disk before the
	# app reads project.godot for it.
	ProjectSettings.save()
	if _link != null:
		_link.send_editor("pluginEnabled", {"id": id, "path": path, "enabled": enabled, "errors": Array(errors)})


## The line to the app, for the agent and the editor's pages. False when the
## line is not open.
func send_to_app(what: String, body: Dictionary) -> bool:
	return _link != null and _link.send_editor(what, body)


## `send_to_app`, with the frame on the socket by the time this returns: for
## one that has to leave before work that holds the main thread starts.
func send_to_app_now(what: String, body: Dictionary) -> bool:
	if _link == null or not _link.send_editor(what, body):
		return false
	_link.flush()
	return true


## The Game screen is showing: the game has the machine.
func is_playing() -> bool:
	return _panel != null and _panel.is_visible_in_tree()


## Starts the scan the app asked for once no scan is running. scanDone goes
## out when that scan has landed: `sources_changed`, which the editor emits at
## the end of every scan, full or changes-only, threaded or not, after it has
## applied what it found and run the imports (editor_file_system.cpp:1140,
## 1737, 1805, 1824). Not `filesystem_changed`: a changes-only scan that found
## nothing never emits it, and one already running when the app asked makes
## the scan() here a no-op while is_scanning() stays true. The id would wait
## for a signal that never comes, and Play fails with editor_scan_timeout.
## `is_scanning()` alone turns false in the scan thread, before the editor
## has applied anything.
func _run_scans() -> void:
	if _scan_waiting.is_empty() or not _scan_running.is_empty():
		return
	var filesystem := EditorInterface.get_resource_filesystem()
	if filesystem.is_scanning():
		return
	# Play reads the scenes from their files; a turn's own scan saves nothing.
	if not _scan_waiting.all(_is_turn_scan):
		_save_unsaved_scenes()
	_scan_running = _scan_waiting
	_scan_waiting = []
	filesystem.scan()
	if not _scan_running.is_empty() and not filesystem.is_scanning():
		# scan() said no: the last threaded scan has ended but is not joined
		# yet (editor_file_system.cpp:1089). Ask again next frame.
		_scan_waiting = _scan_running + _scan_waiting
		_scan_running = []


## The app's ids are numbers, and comparing a number with a string is an
## error in GDScript, so the type is asked first.
static func _is_turn_scan(id: Variant) -> bool:
	return id is String and id == TURN_SCAN


func _on_scan_finished(_sources_exist: bool) -> void:
	if _hosted_lock != "":
		DirAccess.remove_absolute(_hosted_lock)
		_hosted_lock = ""
	if _layout_restored_at_msec == 0:
		_layout_restored_at_msec = Time.get_ticks_msec()
		if _dock_layout != null:
			_dock_layout.refit_chat()
	if _docks_due_back:
		_docks_due_back = false
		if not _view.closes_other_docks():
			_bring_docks_back()
		_note_whose_layout()
	if _scan_running.is_empty():
		return
	for id: Variant in _scan_running:
		if _link != null and not _is_turn_scan(id):
			_link.send_editor("scanDone", {"id": id})
	_scan_running = []


# --- The main scene, open ------------------------------------------------------------

## A project opened in the editor with no scene to restore gets its main scene
## from Godot itself, about 2 s in; a restored layout that holds no scene
## opens nothing. The main
## scene is the game, so when none is open by then it is opened here. The
## empty placeholder tab reads as an open scene with no path.
func _open_main_scene_once() -> void:
	if _open_main_scene_at_msec == 0 or Time.get_ticks_msec() < _open_main_scene_at_msec:
		return
	if EditorInterface.get_resource_filesystem().is_scanning():
		return
	_open_main_scene_at_msec = 0
	if _a_scene_is_open():
		return
	var main := _resource_path(str(ProjectSettings.get_setting("application/run/main_scene", "")))
	if main.is_empty() or not FileAccess.file_exists(main):
		print("flockbay_editor: no main scene to open (%s)" % main)
		return
	EditorInterface.open_scene_from_path(main)


## Godot keeps whichever screen was up last -- its own restore and its own
## open of the main scene included -- so a 2D game can be showing the 3D grid.
## The scene's screen is chosen once, after Godot's own opening has settled,
## and never over the Game screen.
func _pick_screen_once() -> void:
	if _pick_screen_at_msec == 0 or Time.get_ticks_msec() < _pick_screen_at_msec:
		return
	if not _a_scene_is_open():
		return
	_pick_screen_at_msec = 0
	if _panel != null and _panel.is_visible_in_tree():
		return
	_show_scene_screen()


## Where the open scene is built: 2D for a 2D game, 3D for a 3D one, from the
## scene's own root. A scene that is neither leaves the screen as it is.
func _show_scene_screen() -> void:
	var root := EditorInterface.get_edited_scene_root()
	if root is CanvasItem:
		_show_screen("2D")
	elif root is Node3D:
		_show_screen("3D")


static func _a_scene_is_open() -> bool:
	for path in EditorInterface.get_open_scenes():
		if not String(path).is_empty():
			return true
	return false


static func _resource_path(path: String) -> String:
	if path.begins_with("uid://"):
		var id := ResourceUID.text_to_id(path)
		if ResourceUID.has_id(id):
			return ResourceUID.get_id_path(id)
	return path


# --- The window title ------------------------------------------------------------

## The editor rewrites the title on its own — scene changes, the unsaved
## mark, saves (editor_node.cpp:368-384) — straight through the DisplayServer,
## and 4.7 has no way to read a window's title back. So the title is put back after
## each of those, and once a second in case of one not listed here.
func _watch_title() -> void:
	scene_changed.connect(_retitle_soon)
	# EditorPlugin.scene_saved is Godot 4.3's: before it, the title follows
	# the editor's other changes, and a save is not noted.
	if has_signal(&"scene_saved"):
		connect(&"scene_saved", _retitle_soon)
		connect(&"scene_saved", _note_scene_matches_disk)
	FbCompat.undo_redo().version_changed.connect(_retitle_soon)
	# Director rewrites project.godot during a turn; the editor re-reads it and
	# retitles from its own template (editor_node.cpp _update_from_settings).
	ProjectSettings.settings_changed.connect(_retitle_soon)


func _retitle_soon(_why: Variant = null) -> void:
	_apply_title.call_deferred(true)


func _apply_title(force: bool) -> void:
	if not _active:
		return
	var now := Time.get_ticks_msec()
	if not force and now < _title_due_msec:
		return
	var want := FB_TEXT.WINDOW_TITLE.format({"title": _godot_title()})
	# Only the window's: the title the editor draws in its own title bar
	# (macOS) is Godot's own text already, without the engine's name.
	DisplayServer.window_set_title(want)
	_applied_title = want
	_title_due_msec = now + TITLE_REFRESH_MSEC


## The title Godot gives its window, without its own name at the end
## (EditorNode::_update_title): the "(*)" mark while the scene in front has
## unsaved changes, then its file name, then the project's name, so both show
## in the taskbar and Alt+Tab, where a developer looks for unsaved work.
static func _godot_title() -> String:
	var appname := str(ProjectSettings.get_setting("application/config/name", ""))
	var title := appname if not appname.is_empty() else FB_TEXT.WINDOW_TITLE_UNNAMED
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return title
	var edited := root.scene_file_path
	if not edited.is_empty():
		title = FB_TEXT.WINDOW_TITLE_SCENE.format({"scene": edited.get_file(), "title": title})
	if FbCompat.unsaved_scenes().has(edited):
		title = FB_TEXT.WINDOW_TITLE_UNSAVED.format({"title": title})
	return title


# --- JSON --------------------------------------------------------------------------

## JSON numbers arrive as floats; an id goes back as the integer it was (the
## app reads scanDone's id as an unsigned integer).
static func _json_id(value: Variant) -> Variant:
	if value is float:
		var number: float = value
		if number == floorf(number):
			return int(number)
	return value


static func _text(value: Variant) -> String:
	return value if value is String else ""
