extends CanvasLayer

## Play's own layer, and nothing else: F10 for a screenshot, F3 for the frame
## counter, F8 to stop the run, the cursor kept free until the creator clicks
## into the game, the still views' builder marks kept out of the game, each
## person's knobs put on them as the creator set them in the builder, the render
## size and vsync an agent's Play fixed for its run (see This run's render
## size), the seed a run was started with (see This run's seed), and what a
## Play loaded, when the app asks (see What the run loaded).
##
## Esc is the game's in every game, for its own pause menu; this layer only
## frees the cursor on it. F3, F8 and F10 are this layer's unless the game's own
## input map binds them (see Whose keys).
##
## The app writes this into the project beside its other runtimes on every Play
## and mounts it as an autoload, so every world has it whatever it was made
## from. It is not part of the creator's game: an export keeps only the runtime
## half of `stage_generated/`, this is not in it, and the autoload line goes
## with it, so a shipped game carries none of it.
##
## It acts only in a run the app plays (see Whose run). Run by Godot's own
## editor, or exported by it, the game has this layer freed before it does
## anything.
##
## It touches the world only where it says so: the tree is paused only while a
## game that keeps grabbing the cursor waits for the creator's click (see The
## cursor), the sound is muted while the editor's Game screen is not showing the
## game, a screenshot comes from a booth that shares the world's 3D and none of
## anybody's interface, a person's knobs are set through their own people port,
## and the root viewport's content scale and the window's vsync change only in a
## run started with a render size or vsync.
##
## A run with no window has no Game screen (see A run with no window): there it
## only keeps the still views' marks away and puts People's knobs on, and says
## when the game's tree is paused.

## Over a game's own interface, which sits on the layers below it.
const LAYER := 128

const LOCOMOTION_GROUP := "stage.player.locomotion.v1"

## The builder's record of what it has already taught, shared rather than kept
## twice: a creator shown Play's keys once is not shown them again here.
const TEACHING_PATH := "res://.flockbay/builder-teaching.json"
const TEACHING_SCHEMA := "flockbay.builderTeaching.v1"
const TEACHING_CAPTURE_KEYS := "captureKeys"

## Long enough to read a short line twice, short enough that it is gone before
## it is in the way, and at the height the builder's hint strip sits.
const HINT_SECONDS := 4.0
const HINT_FROM_BOTTOM := 124.0

## ---- The screenshot ----------------------------------------------------------
##
## F10 saves a PNG of the 3D world, without any interface, into Pictures,
## then Captures.
const CAPTURE_FOLDER_NAME := "Captures"

## ---- The frame counter -------------------------------------------------------
##
## Off by default. F3 toggles it, unless the game binds F3 (see Whose keys), and
## a file at `.flockbay/show-fps` turns it on at the start. The file is read
## once; counting never touches the disk.
##
## The rate alone does not say what holds it. With vsync on a frame waits for
## the display, so the counter reads the refresh rate however little the frame
## costs: 60 on a 60 Hz monitor, about 32 in a Remote Desktop session. So under
## the rate it names what caps it (vsync, the display's refresh, `max_fps`) and
## what the main viewport's rendering costs before that wait, in CPU and GPU
## time. Not Godot's Process monitor: it counts the vsync wait as process time.
const FPS_FLAG_PATH := "res://.flockbay/show-fps"
const FPS_KEY := KEY_F3

## ---- Whose run ----------------------------------------------------------------
##
## The app ends the command line of every run it plays with this argument,
## after Godot's `--`: Play, a second window, a headless or background run, a
## Video studio capture. A run without it was started by someone else, Godot's
## own editor or an exported build, and there this layer frees itself as it
## becomes ready: no key, no cursor, no window, no seed, no file and no line on
## stdout is its.
const APP_RUN_ARGUMENT := "--flockbay-app-run"

## ---- Whose keys ---------------------------------------------------------------
##
## F3, F8 and F10 are this layer's only while no action in the game's input map
## is bound to them. A game that binds one has it and this layer leaves it
## alone, so one press never does two things. A binding Godot gives an action
## by default (the built-in ui_ actions') is not the game's choice and does not
## count.
##
## Esc is never this layer's: it is the game's, as in the game it exports, where
## its own pause menu is. This layer only frees the cursor on it (see The
## cursor) and leaves the event to the game.
##
## Once per run, when the game binds any of these keys, this layer says on
## stdout which, so whoever reads the run's output knows before they press one.
## Stops the run, as the Stop button on the Game screen does, and as Godot's
## own stop key does in a game started from its editor. In every game, unless
## the game binds the key itself.
const STOP_KEY := KEY_F8
## The meta every event an agent's flockbay_game_input plays carries (the
## input handler's mark). Such a key is the game's alone: this layer answers
## only a person's own presses, so an F3 an agent sends for the game's debug
## view never turns the frame-rate overlay on as well.
const AGENT_INPUT_MARK := "flockbay_agent"
## The autoload the play agent is mounted as.
const PLAY_AGENT_NAME := "StagePlayAgent"
## Every key this layer answers, and what it does with it, in the words the
## line about the game's bindings uses.
const SHELL_KEYS := {
	FPS_KEY: "frame-rate overlay",
	STOP_KEY: "stop key",
	KEY_F10: "screenshot",
}

## ---- How the run ended --------------------------------------------------------
##
## The preview surface every Play mounts says on stdout that the scene tree
## closed, never who closed it, and Godot has no hook on `SceneTree.quit()`.
## This layer adds what it knows, on lines the app reads as the run's end:
##
##   flockbay-game-end left by=stop_key
##       This layer closed the game for the creator, on the stop key. Said
##       before it quits.
##   flockbay-game-end quit_calls <JSON array of strings>
##       The tree closed with neither that nor a close request, so the game's
##       own code quit. Each place its scripts call quit(), as
##       "res://path:line function", the game's own folders before addons/, at
##       most QUIT_CALLS_MOST. The call that ran is one of them unless the game
##       has more than that or reaches quit() by name (`call("quit")`).
const GAME_END_PREFIX := "flockbay-game-end "
const QUIT_CALLS_MOST := 4

## ---- Still views ------------------------------------------------------------
##
## The marks the builder hangs on a still view so it can be picked are builder
## chrome, and a still nobody wired must not take the player's camera.
const STILL_MARK_META := "flockbay_still_mark"
const CAMERA_HOST_CLASS := "PhantomCameraHost"

## ---- Out of sight -------------------------------------------------------------
##
## The app writes whether the editor's Game screen is showing this game,
## `{"shown": bool}`. While it is not, the game keeps running, as a game Godot
## runs does while its developer edits a script, and is silent: an agent can
## still play-test it, and nobody hears a game they cannot see.
## No file, or one that does not say, is shown: a game in its own window is
## always in sight. A headless run reads neither file: it is no Game screen's.
const SHOWN_LOCATOR := "res://.flockbay/play-shown.json"
const SHOWN_EVERY_SECONDS := 0.25
## The app writes whether this game has the keyboard, `{"focused": bool}`, on
## Windows, where the game is a window the editor owns and Godot never hears it
## lose focus. Read with the file above.
const FOCUS_LOCATOR := "res://.flockbay/play-focus.json"
##
## The first press a person makes in this run: a key, a mouse button, a pad
## button or a touch, never an agent's and never one of this layer's own keys.
## Written once per run for the app, `{"schema", "ms"}` with the ms since the
## world was up: it is what "played" means, where a run that started only says
## a process ran.
const FIRST_INPUT_LOCATOR := "res://.flockbay/first-input.json"
const FIRST_INPUT_SCHEMA := "flockbay.firstInput.v1"

## ---- The cursor ---------------------------------------------------------------
##
## The game takes the cursor only once the creator has gone into it. A game
## that captures or confines the mouse before then (MOUSE_MODE_CAPTURED,
## MOUSE_MODE_CONFINED, MOUSE_MODE_CONFINED_HIDDEN), as an FPS does in its
## _ready on a Play that opened by itself, has the mode put back to
## MOUSE_MODE_VISIBLE before the frame is drawn, and "Click to play" shows over
## it. Going in is a person's mouse press in the game, or a key press while it
## has the keyboard, other than Esc and this layer's own keys; an agent's input
## never is. The press goes on to the game, and the last grab the game asked
## for is put on as it does.
##
## Godot applies a mode the moment it is set, so a capture asked for before the
## creator went in still moves the cursor to the game's centre in that frame:
## what this layer guarantees is that the cursor is free again before the frame
## is drawn, not that it never moved.
##
## Out again, the cursor is the creator's. Esc frees it, seen before the game
## sees the key and then left to the game, so the game's own pause still opens.
## The keyboard going to the chat or the editor frees it (FOCUS_LOCATOR), and
## so does the Game screen hiding the game (SHOWN_LOCATOR). Each means a new
## press into the game before it takes the cursor again.
##
## A game that asks again every frame or nearly would move the cursor to its
## centre every frame. After CURSOR_ASKS_BEFORE_PAUSE asks within
## CURSOR_ASK_WINDOW_MS, its tree is paused until the creator goes in.
##
## The first time a grab is held in a run, this layer says so on stdout, for an
## agent driving the run: Input.mouse_mode reads MOUSE_MODE_VISIBLE meanwhile.
## A background run is no Game screen's and is left alone (see A background run).
const CURSOR_GRAB_NAMES := {
	Input.MOUSE_MODE_CAPTURED: "MOUSE_MODE_CAPTURED",
	Input.MOUSE_MODE_CONFINED: "MOUSE_MODE_CONFINED",
	Input.MOUSE_MODE_CONFINED_HIDDEN: "MOUSE_MODE_CONFINED_HIDDEN",
}
const CURSOR_ASKS_BEFORE_PAUSE := 3
const CURSOR_ASK_WINDOW_MS := 1000
const CURSOR_HINT := "Click to play"
const CURSOR_HELD_LINE := "Flockbay Play: the game asked for %s before the creator clicked into it. Play keeps the cursor free until they do, so Input.mouse_mode reads MOUSE_MODE_VISIBLE until then, and mouse look that turns only while the mouse is captured does not turn for flockbay_game_input in this run."

## ---- A run with no window ----------------------------------------------------
##
## A headless run (an agent's `flockbay_run_headless`, a test started from a
## shell) belongs to no Game screen, so nothing of the Game screen's acts in it:
## no pause or mute while the Game screen is hidden, which the files above would
## otherwise ask for after a Stop, no keys, no frame counter, no screenshot,
## and nothing written to the files Play and the app answer through.
## The still views' marks and People's knobs belong to the world and are kept.
##
## A paused tree runs no physics, no Area3D or Area2D overlap and no pausable
## node's processing, which reads in a log like a game that fails. So in a
## headless run this layer says on stdout the first time it sees the tree
## paused, and as the run ends how much of it was paused:
##
##   flockbay-headless-paused frame=<process frame> seconds=<game seconds>
##   flockbay-headless-paused-total frames=<n> seconds=<game seconds> at_end=<0|1>
##
## Nothing here pauses a headless run, so a pause it reports is the game's own.
##
## With no window, Godot gives the root a 64x64 viewport, so a game with no
## stretch mode would lay its UI out in that square and a press or a hover past
## it would land on nothing (measured on 4.7.2: no `mouse_entered` and no
## Button `pressed` from the agent's input at 200 px). As this layer is ready,
## before the game's scene, the root takes the size the project gives its
## window, so the run lays out, hovers and presses as a window that size would.
const HEADLESS_PAUSED_PREFIX := "flockbay-headless-paused"

## ---- A background run -------------------------------------------------------
##
## A background run (`flockbay_run_headless` with `draw`) renders in a window
## of its own that nobody looks at: an agent reads it and takes its pictures
## through its own link. It is no Game screen's either, so it is treated as a
## headless run is above, and as this layer is made, before the first frame is
## drawn, its window is made unfocusable and borderless, moved just past the
## right edge of the rightmost screen, given the size the run asked for
## (FLOCKBAY_BACKGROUND_SIZE, WxH), and its sound is muted. It is kept there
## before every frame is drawn, whatever the game does with its own window.
## Godot clamps a start position given on the command line or in the settings
## back onto a screen, and does not clamp one set while it runs; a window off
## the desktop still draws every frame (measured on 4.7.2: 131 frames in 4 s,
## the rate the screen gave a visible one, and a whole 1280x720 picture).
const BACKGROUND_ENVIRONMENT := "FLOCKBAY_BACKGROUND_RUN"
const BACKGROUND_SIZE_ENVIRONMENT := "FLOCKBAY_BACKGROUND_SIZE"
## How far past the desktop's right edge the window sits.
const BACKGROUND_OFFSET := 64
## A headless run is stopped by Godot's `--quit-after` frame count, which exits
## with code 0 like a game's own quit(0) does, and Godot says neither. So this
## layer says on stdout that it is up, and as the scene tree closes how far the
## run got:
##
##   flockbay-headless-begin
##   flockbay-headless-end frames=<process frames> seconds=<game seconds>
##
## Whoever started the run knows its frame count, and tells the end of the span
## (frames reached it) from the game's own quit (frames short of it). A begin
## with no end is a process that died without closing its tree.
const HEADLESS_BEGIN_LINE := "flockbay-headless-begin"
const HEADLESS_END_PREFIX := "flockbay-headless-end"
## While a headless run goes, this layer writes how far it has got into the
## file the app names here, about once a second of real time, as
## "<process frames> <game seconds>". The file is written whole each time, so
## the app reads it while the run goes whatever the project's log flushing:
## a run whose frames stop moving is one the app can stop early.
const HEADLESS_PROGRESS_ENVIRONMENT := "FLOCKBAY_HEADLESS_PROGRESS"
const HEADLESS_PROGRESS_EVERY_MSEC := 1000

## ---- This run's render size and vsync ---------------------------------------
##
## The Game screen is whatever size the editor's pane is, and vsync follows the
## display (about 32 Hz in a Remote Desktop session), so a frame time measured
## in one Play compares with nothing measured anywhere else. An agent's Play
## may fix both for its one run. The app names them on that run's spawn only,
## so the next Play without them is the game as its project says:
##
##   FLOCKBAY_PLAY_RENDER_SIZE  <width>x<height>
##       The root viewport renders exactly that many pixels: stretch mode
##       viewport at that size, aspect keep, fractional, factor 1. The frame is
##       scaled into the Game screen, with bars where the aspects differ. That
##       changes nothing else of how a game with stretch mode disabled (Godot's
##       default) looks: it is the game in a window that size. A game with its
##       own canvas_items or viewport stretch lays out its 2D, its UI and its
##       Camera2D view at that size instead of its base size for the run, and
##       the line below says so. The root viewport is held rather than the
##       window sized: the window is the Game screen's for the whole run, and
##       Godot refuses a size from a game in the editor's Game screen. Set
##       again once the world is up, over a content scale the game's own
##       _ready chose; a change the game makes later is the game's.
##   FLOCKBAY_PLAY_VSYNC  on | off
##       The window's vsync mode. Engine.max_fps still caps the rate.
##
## A few frames after the world is up, once a frame has been presented in the
## mode asked for, this layer says on stdout what the run renders at and its
## vsync, read back from the engine, asked for or not:
##
##   Flockbay Play: this run renders 1920x1080 (asked for this run) in the 1337x974 Game screen, its 2D and UI laid out at 1920x1080 rather than at its 1152x648 design size (stretch mode canvas_items); vsync off (asked for this run).
##
## The size is read off the root's render target: a canvas_items root's
## ViewportTexture.get_size() carries the 2D stretch a second time.
const RENDER_SIZE_ENVIRONMENT := "FLOCKBAY_PLAY_RENDER_SIZE"
const VSYNC_ENVIRONMENT := "FLOCKBAY_PLAY_VSYNC"
const RUN_RENDERS_PREFIX := "Flockbay Play: this run renders "

## ---- This run's seed --------------------------------------------------------
##
## Godot seeds its global random number generator from the clock at start, so
## no two runs of a game that rolls repeat. An agent's Play, a headless run and
## a capture may name a seed for their run, a whole number:
##
##   FLOCKBAY_RUN_SEED  <integer>
##       Given to seed() in this layer's _init. Godot makes every autoload,
##       then the main scene's nodes, before any of them is ready, so the seed
##       is in place for every autoload's _ready and all of the main scene. An
##       autoload listed ahead of this one is made first: what its _init or a
##       variable initializer rolls is not seeded.
##
## Said on stdout as it is set, in a windowed run and a headless one alike:
##
##   Flockbay Play: this run's global random seed is 7.
##
## Nothing in this layer rolls the global generator, so pressing one of its
## keys never moves the game's numbers.
const RUN_SEED_ENVIRONMENT := "FLOCKBAY_RUN_SEED"
const RUN_SEED_PREFIX := "Flockbay Play: this run's global random seed is "

## ---- Record and replay -------------------------------------------------------
##
## A Play started to record (FLOCKBAY_PLAY_RECORD, the recording's name) keeps
## every input event a person makes in the game, stamped with the physics
## ticks the game had run when it came, in .flockbay/recordings/<name>.json,
## with the run's seed and fixed step:
##
##   {schemaVersion, name, seed, fixedFps, tps, ticks, events: [[tick, event]]}
##
## An event is {t: key | button | motion | pad | axis, ...}, as Video studio's
## autopilot keeps one, so the capture replays the same file. This layer's own
## keys and an agent's input are not the person's play and are not kept. The file is written every second and as
## the tree closes, so a Stop that ends the process loses at most a second.
##
## A run started to replay one (FLOCKBAY_RUN_REPLAY, the file's res:// path),
## a Play or a headless run, sends each event back before the tick it was
## kept at: as the tick before it ends, once every node has had its
## _physics_process, and flushes it. That is when the person's key arrived,
## between two ticks, so the game reads it on the same tick as it did then,
## pressed and just pressed alike. Sent inside its own tick it would read
## as just pressed a tick late: Godot gives input that arrives inside a
## physics tick to the next one. Events kept before any tick ran go in as
## the first tick begins. Replayed events carry the
## agent's mark, so this layer's keys do not answer them. In a window, a
## person's own press ends the replay, everything it held let go. A recording
## that names a `check` (Reproduce, replaying a tester's session) gets the
## playtest recorder as this layer's child, writing this run's timeline
## beside the tester's. It says on stdout as it begins and as it ends:
##
##   Flockbay Play: replaying "<name>": 312 events over 1200 ticks.
##   Flockbay Play: replay "<name>" ended: all 312 events played by tick 1200.
##   Flockbay Play: replay "<name>" stopped at tick 640: a person pressed Space.
const RECORD_ENVIRONMENT := "FLOCKBAY_PLAY_RECORD"
const REPLAY_ENVIRONMENT := "FLOCKBAY_RUN_REPLAY"
const FIXED_FPS_ENVIRONMENT := "FLOCKBAY_RUN_FIXED_FPS"
const RECORDINGS_FOLDER := "res://.flockbay/recordings"
const RECORDING_SCHEMA := "flockbay.recording.v1"
const RECORDING_WRITE_EVERY_TICKS := 60
const REPLAY_PREFIX := "Flockbay Play: "
## Process frames from the world being up to the line: the swap chain takes a
## new vsync mode as it presents, and falls back to vsync on where the driver
## has no other, so the mode read back after that is the one the run has.
const RUN_RENDERS_AFTER_FRAMES := 3

## ---- What the run loaded -------------------------------------------------------
##
## A Play the app starts with FLOCKBAY_SCENE_READBACK_NONCE, a nonce of that
## start's, writes what it loaded once the world has run a frame: the scene it
## came up with and that file's hash, what the engine renders with, the
## capability scenes the tree holds twice, and what the world declares that the
## engine cannot produce or compile. The app reports it beside the run and
## never stops the run over it. The file is written under a temporary name and
## renamed, so it is never read half written:
##
##   {schemaVersion, nonce, scenePath, sceneSha256, loaded, instantiated,
##    renderingMethod, renderingDriver, duplicateCapabilityMounts,
##    dependencyResolution}
const SCENE_READBACK_ENVIRONMENT := "FLOCKBAY_SCENE_READBACK_NONCE"
const SCENE_READBACK_PATH := "res://.flockbay/play-scene-readback.json"
const SCENE_READBACK_SCHEMA := "flockbay.nativeSceneProbe.v2"
const STAGE_CAPABILITY_ROOT := "res://stage_generated/capabilities/"
## How many references the walk asks the engine for, and how many of those it
## cannot produce or compile are named. The counts stay exact past the second;
## the app reads lists of at most that many.
const DEPENDENCY_WALK_LIMIT := 4096
const DEPENDENCY_REPORT_LIMIT := 32

## ---- People -------------------------------------------------------------------

## What the creator set each person's knobs to in the builder,
## `{"schema": ..., "people": {who: {knob: value}}}`. `who` is the person's
## path from the node under the tree's root that holds them (the capability
## host), the path the builder names them by in the editor.
const PEOPLE_SETTINGS_LOCATOR := "res://.flockbay/people-settings.json"
const PEOPLE_SETTINGS_SCHEMA := "flockbay.peopleSettings.v1"
const PEOPLE_PORT := "stage.people.control.v1"

## ---- The look ---------------------------------------------------------------
##
## Flockbay's look for what this layer draws: Figtree beside this file, the
## app's dark roles, its radii and its spacings. Roles, never colours in the
## descriptions, so every part reads as what it is for.
const FONT_FILE := "figtree.woff2"
## Figtree is a variable font whose default instance is Light 300, so every
## face this layer uses names its weight.
const FONT_WEIGHTS := {
	"regular": 400,
	"medium": 500,
	"semibold": 600,
}

const COLORS := {
	"panel": Color(0.1255, 0.1216, 0.1098, 0.94),
	"edge": Color(0.2078, 0.1961, 0.1765),
	"shadow": Color(0.0, 0.0, 0.0, 0.35),
	"raised": Color(0.1647, 0.1569, 0.1451),
	"text": Color(0.9490, 0.9373, 0.9098),
	"textMuted": Color(0.6902, 0.6745, 0.6353),
	"textFaint": Color(0.6039, 0.5882, 0.5529),
}

const METRICS := {
	"radiusPanel": 16,
	"panelPadding": 16,
	"textSize": 15,
	"labelSize": 13,
	"borderWidth": 1,
	"shadowSize": 18,
	"shadowDrop": 4,
}

## Any radius at least this large is a pill: half the height, whatever that is.
const ROUND := 999
## Icons are rasterised at twice the size they are drawn.
const ICON_OVERSAMPLE := 2.0
const KEYCAP_HEIGHT := 20.0

## Drawn white and tinted to a role where they are used.
const ICONS := {
	"alert": "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\" viewBox=\"0 0 16 16\"><g fill=\"none\" stroke=\"#ffffff\" stroke-width=\"1.3333\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path transform=\"translate(1.4 2.4)\" d=\"M 6.6 4.2 L 6.6 7.6 M 6.6 9.2 L 6.6 9.4 M 6.6 0 L 13.2 11.2 L 0 11.2 L 6.6 0 Z\"/></g></svg>",
	"view": "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"20\" height=\"20\" viewBox=\"0 0 24 24\"><g fill=\"none\" stroke=\"#ffffff\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z\"/><circle cx=\"12\" cy=\"13\" r=\"3\"/></g></svg>",
}


## True from the first frame the world is up, and never before: nothing here
## answers a key while there is no world to answer it about.
var _begun := false
## When the world came up, in the engine's ms, and whether this run's first
## press has been said.
var _begun_at_ms := 0
var _first_input_said := false
## Every control a description named, for anything that has to find one later.
var _parts: Dictionary = {}
var _faces: Dictionary = {}
var _toast: Control = null
var _toast_row: Control = null
var _toast_generation := 0
var _taught: Dictionary = {}
var _capture_busy := false
var _fps_on := false
var _fps_panel: PanelContainer = null
var _fps_label: Label = null
var _fps_window := 0.0
var _fps_frames := 0
var _fps_avg_ms := 0.0
var _fps_cpu_sum := 0.0
var _fps_gpu_sum := 0.0
var _fps_capped_by := ""
var _fps_cost := ""
var _shown_wait := 0.0
## Whether the game had the keyboard at the last read, and the key and button
## presses the game still holds, by what was pressed.
var _had_focus := true
var _focus_read := false
var _held_input: Dictionary = {}
## The cursor (see The cursor): whether the creator has gone into the game since
## it was last freed, the grab the game asked for while one is held back, when
## it asked within the window, whether this layer paused the tree over it, and
## whether the hold has been said.
var _cursor_in := false
var _cursor_held := false
var _cursor_wanted: Input.MouseMode = Input.MOUSE_MODE_VISIBLE
var _cursor_asks: Array[int] = []
var _cursor_paused := false
var _cursor_held_said := false
var _cursor_hint: Control = null
## What this layer did while the game was out of sight, so coming back undoes
## that and nothing else: a game that muted itself stays as it chose.
var _hidden_muted := false
## The saved knobs by person, and the names those people go by (each path's
## last part), so a node that enters is looked at only when its name is one.
var _people_saved: Dictionary = {}
var _people_names: Dictionary = {}
## People who entered and whose knobs are not on them yet.
var _people_waiting: Array = []
var _people_look_queued := false
## Whether this layer closed the game, and whether its window was asked to
## close: after either, the game's own code did not end the run.
var _left := false
var _close_requested := false
## A run with no window, and what this layer has seen of the tree's pause in
## it: game time so far, the frames it was paused, and whether that was said.
var _headless := false
var _headless_seconds := 0.0
var _headless_paused_frames := 0
var _headless_paused_seconds := 0.0
var _headless_pause_said := false
## Where a headless run's progress is written, and when it last was.
var _headless_progress_path := ""
var _headless_progress_at_msec := -HEADLESS_PROGRESS_EVERY_MSEC
## A background run's window size, as the run asked; zero when it asked none.
var _background_size := Vector2i.ZERO
## The render size and vsync this run was started with, when it was, and the
## frames left before the line that says what it renders at (-1: said).
var _asked_render_size := Vector2i.ZERO
## The root's own stretch mode, design size and scale, read before the render
## size was first held; empty until then.
var _own_stretch: Array = []
var _vsync_asked := false
var _asked_vsync: DisplayServer.VSyncMode = DisplayServer.VSYNC_ENABLED
var _renders_said_in := -1
## Agent pictures being drawn with this layer hidden, and whether any of it
## was showing when the first of them began.
var _picture_holds := 0
var _showing_under_picture := false
## The window size an agent's picture holds the window at, kept over a
## background run's own size while it does; zero when none does.
var _picture_window := Vector2i.ZERO
## The recording this run keeps, its events and the game ticks run so far.
var _recording := ""
var _recorded: Array = []
var _recorded_ticks := 0
## The recording this run replays: its name, events, the next to send, the
## ticks run, and what it holds down.
var _replay := ""
var _replay_events: Array = []
var _replay_next := 0
var _replay_ticks := 0
## Whether the tick under way counts for the replay (a paused tree's does
## not), decided as it begins, the way the recording counted it.
var _replay_tick_counts := false
## Whether the events kept before any tick ran have gone in.
var _replay_opened := false
## Says when each physics tick's nodes are done.
var _replay_tick_end: Node = null
var _replay_held: Dictionary = {}
## Whether the app plays this run (see Whose run): read once, as this layer is
## made, and nothing below acts without it.
var _app_run := false


func _init() -> void:
	_app_run = OS.get_cmdline_user_args().has(APP_RUN_ARGUMENT)
	if not _app_run:
		return
	_seed_the_run()
	if not OS.get_environment(BACKGROUND_ENVIRONMENT).is_empty():
		_go_to_the_background()


## A background run's window: unfocusable, borderless, off every screen, at the
## size asked, and silent.
func _go_to_the_background() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	var asked := OS.get_environment(BACKGROUND_SIZE_ENVIRONMENT).split("x")
	if asked.size() == 2 and asked[0].is_valid_int() and asked[1].is_valid_int():
		_background_size = Vector2i(maxi(1, asked[0].to_int()), maxi(1, asked[1].to_int()))
	_keep_in_the_background()
	RenderingServer.frame_pre_draw.connect(_keep_in_the_background)
	AudioServer.set_bus_mute(0, true)


## A run with no window: the root at the size the project gives its window
## (the override when set, else the viewport size), rather than the 64x64
## Godot gives it. Set as this layer is ready: set while it is made, the root
## is back at 64x64 by the game's first frame.
func _size_the_headless_root() -> void:
	var width := int(ProjectSettings.get_setting("display/window/size/window_width_override", 0))
	var height := int(ProjectSettings.get_setting("display/window/size/window_height_override", 0))
	if width <= 0 or height <= 0:
		width = int(ProjectSettings.get_setting("display/window/size/viewport_width", 1152))
		height = int(ProjectSettings.get_setting("display/window/size/viewport_height", 648))
	get_tree().root.size = Vector2i(maxi(1, width), maxi(1, height))


## Puts a background run's window back off the desktop whenever the game has
## taken it, right before each frame is drawn. A game's own fullscreen or
## maximize puts its window on the screen nearest it, which from here is the
## rightmost one (`window_get_current_screen` is MONITOR_DEFAULTTONEAREST), and
## Godot ignores a position set on a fullscreen or maximized window, so the
## mode is made windowed first. A game that centres or moves its window, or
## sizes it, is put back the same way. Screens are read each time: one plugged
## in to the right while the run goes would otherwise show it.
func _keep_in_the_background() -> void:
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	if not DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS):
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	var right := 0
	for screen in DisplayServer.get_screen_count():
		right = maxi(right, DisplayServer.screen_get_position(screen).x + DisplayServer.screen_get_size(screen).x)
	var parked := Vector2i(right + BACKGROUND_OFFSET, 0)
	if DisplayServer.window_get_position() != parked:
		DisplayServer.window_set_position(parked)
	var kept_size := _picture_window if _picture_window != Vector2i.ZERO else _background_size
	if kept_size != Vector2i.ZERO and DisplayServer.window_get_size() != kept_size:
		DisplayServer.window_set_size(kept_size)


func _ready() -> void:
	# A run the app did not start: gone before its first frame, and no
	# callback of this layer's runs until then.
	if not _app_run:
		process_mode = Node.PROCESS_MODE_DISABLED
		queue_free()
		return
	# F8, F10 and the cursor answer while the tree is paused, the game's own
	# pause included, and a headless run's pause is only seen from a node that
	# runs through it.
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = LAYER
	_headless = DisplayServer.get_name() == "headless" or not OS.get_environment(BACKGROUND_ENVIRONMENT).is_empty()
	if DisplayServer.get_name() == "headless":
		_size_the_headless_root()
	if _headless:
		print(HEADLESS_BEGIN_LINE)
		_headless_progress_path = OS.get_environment(HEADLESS_PROGRESS_ENVIRONMENT)
	else:
		# Before the first frame, so the run never draws one at the Game
		# screen's size.
		_take_the_runs_settings()
		# The root window hears every event before any node's _input, so Esc
		# frees the cursor even in a game that marks Esc handled.
		get_tree().root.window_input.connect(_watch_the_cursor)
		# After every node's frame, so a grab asked for anywhere in it is put
		# back before the frame is drawn.
		RenderingServer.frame_pre_draw.connect(_hold_the_cursor)
	# Before the world is up: people enter with it.
	_listen_for_people()
	# From the first physics tick: a replay's tick 0 is the game's first.
	_begin_recording_or_replay()


func _process(delta: float) -> void:
	if _headless:
		_watch_the_headless_pause(delta)
	if not _begun:
		_begin_once_the_world_is_up()
		return
	if _headless:
		return
	# Also here: a frame that is not drawn has no frame_pre_draw.
	_hold_the_cursor()
	_count_frames(delta)
	_follow_the_game_screen(delta)
	_say_what_the_run_renders_when_due()


## Counts the game time a headless run has had, and the part of it the tree was
## paused, and says so the first time it is.
func _watch_the_headless_pause(delta: float) -> void:
	_headless_seconds += delta
	_say_the_headless_progress()
	var tree := get_tree()
	if tree == null or not tree.paused:
		return
	_headless_paused_frames += 1
	_headless_paused_seconds += delta
	if _headless_pause_said:
		return
	_headless_pause_said = true
	print("%s frame=%d seconds=%.2f" % [HEADLESS_PAUSED_PREFIX, Engine.get_process_frames(), _headless_seconds])


## Writes how far the headless run has got to the app's progress file, at
## most once a `HEADLESS_PROGRESS_EVERY_MSEC` of real time. Nothing to do when
## the app named no file.
func _say_the_headless_progress() -> void:
	if _headless_progress_path.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now - _headless_progress_at_msec < HEADLESS_PROGRESS_EVERY_MSEC:
		return
	_headless_progress_at_msec = now
	var file := FileAccess.open(_headless_progress_path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string("%d %.2f" % [Engine.get_process_frames(), _headless_seconds])
	file.close()


## Takes this whole layer off the screen for the frame an agent's picture of
## the game is drawn, so the picture is the game's alone. Answers whether any
## of it was showing: the frame-rate overlay, a toast or "Click to play".
## Pictures can overlap; the layer comes back when the last of them is done.
func hide_for_picture() -> bool:
	var showing := _picture_holds == 0 and visible and (_fps_on or (_toast != null and _toast.visible) \
		or (_cursor_hint != null and _cursor_hint.visible))
	if _picture_holds > 0:
		showing = _showing_under_picture
	else:
		_showing_under_picture = showing
	_picture_holds += 1
	visible = false
	return showing


func show_after_picture() -> void:
	_picture_holds = maxi(0, _picture_holds - 1)
	if _picture_holds == 0:
		visible = true


## An agent's picture holds the game's window at `size` for its frame, or
## lets go of it with zero: a background run keeps its window at that size
## meanwhile, rather than its own.
func hold_window_for_picture(size: Vector2i) -> void:
	_picture_window = size


## Four times a second: muted while the Game screen is not showing this game,
## and as it was when it is again. The game keeps running either way.
func _follow_the_game_screen(delta: float) -> void:
	_shown_wait -= delta
	if _shown_wait > 0.0:
		return
	_shown_wait = SHOWN_EVERY_SECONDS
	var focused := _game_has_focus()
	if _had_focus and not focused:
		_let_go_of_held_input()
		# Only a loss seen, not the first read: a click into the game in the
		# run's first quarter second would otherwise be undone by it.
		if _focus_read:
			_free_the_cursor()
	_had_focus = focused
	_focus_read = true
	if not _game_is_shown():
		_free_the_cursor()
		if not AudioServer.is_bus_mute(0):
			AudioServer.set_bus_mute(0, true)
			_hidden_muted = true
		return
	if _hidden_muted:
		_hidden_muted = false
		AudioServer.set_bus_mute(0, false)


func _game_has_focus() -> bool:
	if not FileAccess.file_exists(FOCUS_LOCATOR):
		return true
	var said: Variant = JSON.parse_string(FileAccess.get_file_as_string(FOCUS_LOCATOR))
	if said is Dictionary and (said as Dictionary).get("focused") is bool:
		return bool((said as Dictionary)["focused"])
	return true


## Godot lets go of held keys only when its own window is deactivated, and the
## game here is a window that is never activated: a key held while the creator
## clicked the chat or the editor had its key-up go there, and the player
## walked on. So each key and button the game still holds is let go of the way
## the hardware would have, and then any action still down.
##
## What an agent's input timeline holds is not a person's hand on the keyboard:
## the keyboard being elsewhere is how an agent's run always is, and its
## timeline lets go of its own keys when it ends. Its keys and buttons are
## never noted here, and an action it holds is left down.
func _let_go_of_held_input() -> void:
	var held := _held_input.values()
	_held_input.clear()
	for pressed: InputEvent in held:
		var up := pressed.duplicate() as InputEvent
		if up is InputEventKey:
			(up as InputEventKey).pressed = false
			(up as InputEventKey).echo = false
		elif up is InputEventMouseButton:
			(up as InputEventMouseButton).pressed = false
		Input.parse_input_event(up)
	var agent_input := _agent_input()
	for action: StringName in InputMap.get_actions():
		if not Input.is_action_pressed(action):
			continue
		if agent_input != null and agent_input.holds_action(action):
			continue
		Input.action_release(action)


## The play agent's input handler, when this run has one that says what its
## timelines hold; null in a run with no agent.
func _agent_input() -> Object:
	var agent := get_node_or_null("/root/" + PLAY_AGENT_NAME)
	if agent == null or not agent.has_method("handler"):
		return null
	var input: Object = agent.handler("input")
	return input if input != null and input.has_method("holds_action") else null


## What the game holds: every key and mouse button a person has down, by what
## was pressed.
func _note_held_input(event: InputEvent) -> void:
	if event.has_meta(AGENT_INPUT_MARK):
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.echo:
			return
		var which := "key:%d:%d" % [key.keycode, key.physical_keycode]
		if key.pressed:
			_held_input[which] = key
		else:
			_held_input.erase(which)
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		var which := "button:%d" % button.button_index
		if button.pressed:
			_held_input[which] = button
		else:
			_held_input.erase(which)


func _note_first_input(event: InputEvent) -> void:
	if _first_input_said or not _begun or event.has_meta(AGENT_INPUT_MARK):
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if SHELL_KEYS.has(key.keycode) and _key_is_ours(key.keycode):
			return
	elif event is InputEventMouseButton or event is InputEventJoypadButton or event is InputEventScreenTouch:
		if not event.is_pressed():
			return
	else:
		return
	_first_input_said = true
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.flockbay"))
	var file := FileAccess.open(FIRST_INPUT_LOCATOR, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"schema": FIRST_INPUT_SCHEMA,
		"ms": Time.get_ticks_msec() - _begun_at_ms,
	}))
	file.close()


func _game_is_shown() -> bool:
	if not FileAccess.file_exists(SHOWN_LOCATOR):
		return true
	var said: Variant = JSON.parse_string(FileAccess.get_file_as_string(SHOWN_LOCATOR))
	if said is Dictionary and (said as Dictionary).get("shown") is bool:
		return bool((said as Dictionary)["shown"])
	return true


## Every event, before the game has it: a person's press into the game lets it
## take the cursor, and their Esc frees the cursor. Nothing is marked handled.
func _watch_the_cursor(event: InputEvent) -> void:
	if event.has_meta(AGENT_INPUT_MARK) or not event.is_pressed() or event.is_echo():
		return
	if event is InputEventKey:
		var keycode := (event as InputEventKey).keycode
		if keycode == KEY_ESCAPE:
			_free_the_cursor()
			return
		if SHELL_KEYS.has(keycode) and _key_is_ours(keycode):
			return
		_go_into_the_game()
	elif event is InputEventMouseButton:
		# A turn of the wheel over the game is not choosing to play it.
		if (event as InputEventMouseButton).button_index in [
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT,
		]:
			return
		_go_into_the_game()


## The creator went into the game: the grab it asked for, held until now, is
## put on, and a tree paused over it runs again.
func _go_into_the_game() -> void:
	_cursor_in = true
	if not _cursor_held:
		return
	_cursor_held = false
	_cursor_asks.clear()
	_show_cursor_hint()
	if _cursor_paused:
		_cursor_paused = false
		if get_tree() != null:
			get_tree().paused = false
	Input.mouse_mode = _cursor_wanted


## The cursor is the creator's again, until their next press into the game.
func _free_the_cursor() -> void:
	_cursor_in = false
	_hold_the_cursor()


## A grab the creator has not gone into the game for is put back to visible,
## remembered for when they do, and "Click to play" shows. A game that keeps
## asking is paused until then.
func _hold_the_cursor() -> void:
	if _left or _cursor_in:
		return
	var mode := Input.mouse_mode
	if not CURSOR_GRAB_NAMES.has(mode):
		return
	_cursor_wanted = mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var now := Time.get_ticks_msec()
	if not _cursor_held:
		_cursor_held = true
		_cursor_asks.clear()
		_show_cursor_hint()
		if not _cursor_held_said:
			_cursor_held_said = true
			print(CURSOR_HELD_LINE % CURSOR_GRAB_NAMES[mode])
	_cursor_asks.append(now)
	while not _cursor_asks.is_empty() and now - _cursor_asks[0] > CURSOR_ASK_WINDOW_MS:
		_cursor_asks.pop_front()
	if _cursor_asks.size() < CURSOR_ASKS_BEFORE_PAUSE or _cursor_paused:
		return
	var tree := get_tree()
	if tree != null and not tree.paused:
		_cursor_paused = true
		tree.paused = true


## Whether this layer holds the tree paused over a game that keeps asking for
## the cursor, until the creator goes into the game (see The cursor). The play
## agent's time handler names this pause apart from the game's own, since an
## agent's input never ends it.
func holds_the_cursor_pause() -> bool:
	return _cursor_paused and get_tree() != null and get_tree().paused


## A pill in the middle of the game that a click goes straight through.
func _build_cursor_hint() -> void:
	var holder := _build({
		"kind": "panel",
		"name": "cursorHint",
		"at": "centre",
		"role": "panel",
		"edgeRole": "edge",
		"radius": ROUND,
		"padding": Vector2(16.0, 10.0),
		"child": {"kind": "text", "text": CURSOR_HINT, "role": "text", "weight": "medium"},
	})
	if holder == null:
		return
	var pill: Variant = _parts.get("cursorHint")
	if pill is Control:
		(pill as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	_cursor_hint = holder
	_show_cursor_hint()


func _show_cursor_hint() -> void:
	if _cursor_hint != null and is_instance_valid(_cursor_hint):
		_cursor_hint.visible = _cursor_held


## The first frame there is a scene. Autoloads are up before the world is, and
## the player, its camera and the still views are the world's.
func _begin_once_the_world_is_up() -> void:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return
	_begun = true
	_begun_at_ms = Time.get_ticks_msec()
	_say_what_the_run_loaded_when_asked()
	if _headless:
		_put_still_marks_away()
		return
	_hold_the_render_size()
	_renders_said_in = RUN_RENDERS_AFTER_FRAMES
	_load_faces()
	_read_teaching()
	_build_toast()
	_build_cursor_hint()
	_build_fps()
	_put_still_marks_away()
	_teach_capture_keys()
	_say_whose_keys()


func _input(event: InputEvent) -> void:
	# A headless run's input is a test's own.
	if _headless:
		return
	# A playtest's report card is open: its keys are the tester's note.
	if _playtest_reporting():
		return
	_note_held_input(event)
	_note_first_input(event)
	_keep_or_stop_for(event)
	# An agent's input is for the game: none of this layer's keys answer it.
	if not _begun or not (event is InputEventKey) or event.has_meta(AGENT_INPUT_MARK):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.keycode == FPS_KEY and _key_is_ours(FPS_KEY):
		_fps_on = not _fps_on
		_apply_fps()
		_handled()


func _unhandled_input(event: InputEvent) -> void:
	if _headless or not _begun or not (event is InputEventKey) or event.has_meta(AGENT_INPUT_MARK):
		return
	if _playtest_reporting():
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if not (key.keycode in [KEY_F10, STOP_KEY]) or not _key_is_ours(key.keycode):
		return
	match key.keycode:
		KEY_F10:
			_take_screenshot()
			_handled()
		STOP_KEY:
			_handled()
			_leave("stop_key")


## The playtest recorder, when this run is a playtest.
func _playtest_recorder() -> Node:
	var recorder := get_node_or_null("/root/FlockbayPlaytestRecorder")
	if recorder == null or not recorder.has_method("is_recording") or not recorder.is_recording():
		return null
	return recorder


func _playtest_reporting() -> bool:
	var recorder := _playtest_recorder()
	return recorder != null and recorder.has_method("is_reporting") and recorder.is_reporting()


## Whether a key is this layer's to answer in this game.
func _key_is_ours(keycode: Key) -> bool:
	return not _game_binds(keycode)


func _game_binds(keycode: Key) -> bool:
	return not _game_bindings(keycode).is_empty()


## The game's own actions bound to this key, by any of the three ways an event
## can name one. Godot's default binding of an action is not the game's.
func _game_bindings(keycode: Key) -> PackedStringArray:
	var actions := PackedStringArray()
	for action: StringName in InputMap.get_actions():
		if _events_name_key(InputMap.action_get_events(action), keycode) and not _godot_binds(action, keycode):
			actions.append(String(action))
	return actions


static func _events_name_key(events: Array, keycode: Key) -> bool:
	for bound: Variant in events:
		if not (bound is InputEventKey):
			continue
		var key := bound as InputEventKey
		if key.keycode == keycode or key.physical_keycode == keycode or key.key_label == keycode:
			return true
	return false


## Whether the action's default, as Godot itself defines it, binds the key:
## the built-in ui_ actions every game has without choosing them. An action
## the game made has no default.
static func _godot_binds(action: StringName, keycode: Key) -> bool:
	var default: Variant = ProjectSettings.property_get_revert("input/" + String(action))
	if not (default is Dictionary) or not ((default as Dictionary).get("events") is Array):
		return false
	return _events_name_key((default as Dictionary)["events"], keycode)


## Once per run: each key this layer would answer that the game's own input
## map binds, and the actions on it, on one line of stdout. Nothing when the
## game binds none of them.
func _say_whose_keys() -> void:
	var said := PackedStringArray()
	for keycode: Key in SHELL_KEYS:
		var actions := _game_bindings(keycode)
		if actions.is_empty():
			continue
		said.append("%s (%s) is the game's, and Play's %s stays off it" % [
			OS.get_keycode_string(keycode), ", ".join(actions), SHELL_KEYS[keycode]])
	if not said.is_empty():
		print("Flockbay Play keys the game binds: " + "; ".join(said) + ".")


func _handled() -> void:
	var viewport := get_viewport()
	if viewport != null:
		viewport.set_input_as_handled()


## ---- How the run ended ---------------------------------------------------------


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_close_requested = true


## The tree is closing. With neither this layer nor a close request behind it,
## the game's own code quit, and every place it can have done so is said. A
## headless run says how much of it the tree was paused, when it was, and how
## many frames and how much game time it ran.
func _exit_tree() -> void:
	if not _app_run:
		return
	_save_recording()
	if not _replay.is_empty():
		_end_replay("the run ended at tick %d, after %d of %d events" % [_replay_ticks, _replay_next, _replay_events.size()])
	if _headless:
		if _headless_pause_said:
			var tree := get_tree()
			print("%s-total frames=%d seconds=%.2f at_end=%d" % [
				HEADLESS_PAUSED_PREFIX,
				_headless_paused_frames,
				_headless_paused_seconds,
				1 if tree != null and tree.paused else 0,
			])
		print("%s frames=%d seconds=%.2f" % [HEADLESS_END_PREFIX, Engine.get_process_frames(), _headless_seconds])
		return
	if _left or _close_requested:
		return
	print(GAME_END_PREFIX + "quit_calls " + JSON.stringify(_quit_calls().slice(0, QUIT_CALLS_MOST)))


## Every place the project's scripts call quit(), the game's own folders
## before res://addons/.
func _quit_calls() -> Array[String]:
	var patterns := {
		"gd": RegEx.create_from_string("\\bquit\\s*\\("),
		"cs": RegEx.create_from_string("\\.\\s*Quit\\s*\\("),
		"func": RegEx.create_from_string("^\\s*(?:static\\s+)?func\\s+([A-Za-z_]\\w*)"),
		"editor": RegEx.create_from_string(
			"(?m)^\\s*extends\\s+Editor\\w*\\b|\\bclass\\s+\\w+\\s*:\\s*Editor\\w*\\b"
		),
	}
	var own: Array[String] = []
	var addons: Array[String] = []
	_find_quit_calls("res://", patterns, own, addons)
	own.append_array(addons)
	return own


## Every quit() call in the GDScript and C# under `folder`, those under
## res://addons/ kept apart from the game's own. Not read: hidden folders,
## folders Godot ignores (a `.gdignore` in them), this layer, and scripts that
## extend an editor class, which never run in a game.
func _find_quit_calls(
	folder: String, patterns: Dictionary, own: Array[String], addons: Array[String]
) -> void:
	var dir := DirAccess.open(folder)
	if dir == null or dir.file_exists(".gdignore"):
		return
	var this_layer := String((get_script() as Script).resource_path)
	for name: String in dir.get_files():
		var path := folder.path_join(name)
		var kind := name.get_extension().to_lower()
		if path == this_layer or not (kind == "gd" or kind == "cs"):
			continue
		var found := _quit_calls_in(path, kind == "cs", patterns)
		if path.begins_with("res://addons/"):
			addons.append_array(found)
		else:
			own.append_array(found)
	for name: String in dir.get_directories():
		if not name.begins_with("."):
			_find_quit_calls(folder.path_join(name), patterns, own, addons)


## The quit() calls in one script, each as "res://path:line function", naming
## the function it sits in when the script is GDScript. A function called quit
## being declared, and a call behind a comment mark, are not calls.
func _quit_calls_in(path: String, csharp: bool, patterns: Dictionary) -> Array[String]:
	var found: Array[String] = []
	var text := FileAccess.get_file_as_string(path)
	if text.findn("quit") < 0 or (patterns["editor"] as RegEx).search(text) != null:
		return found
	var call_pattern := patterns["cs" if csharp else "gd"] as RegEx
	var comment := "//" if csharp else "#"
	var function := ""
	var lines := text.split("\n")
	for at in lines.size():
		var line := lines[at]
		if not csharp:
			var declared := (patterns["func"] as RegEx).search(line)
			if declared != null:
				function = declared.get_string(1)
		var commented := line.find(comment)
		for hit: RegExMatch in call_pattern.search_all(line):
			var start := hit.get_start()
			if commented >= 0 and commented < start:
				break
			if line.substr(0, start).strip_edges().ends_with("func"):
				continue
			found.append("%s:%d%s" % [path, at + 1, "" if function.is_empty() else " " + function])
			break
	return found


## The game window closes, for the creator. The app stays. What they pressed
## is said first, so the run's end reads as theirs and not the game's.
func _leave(by: String) -> void:
	_left = true
	print(GAME_END_PREFIX + "left by=" + by)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().quit()


## `Atom / Keycap`: 20 tall, r6, pad 6/3, raised with an edge, 11 SemiBold in
## `textFaint`. As wide as the glyph.
func _keycap(label: String) -> Dictionary:
	return {
		"kind": "panel",
		"role": "raised",
		"edgeRole": "edge",
		"radius": 6,
		"padding": Vector2(6.0, 3.0),
		"size": Vector2(0.0, KEYCAP_HEIGHT),
		"child": {
			"kind": "row",
			"align": "centre",
			"children": [{
				"kind": "text",
				"text": label,
				"role": "textFaint",
				"textSize": 11,
				"weight": "semibold",
			}],
		},
	}


## ---- What the screenshot says back ---------------------------------------------


func _build_toast() -> void:
	var holder := _build({
		"kind": "panel",
		"name": "captureToast",
		"at": "bottom",
		"fromBottom": HINT_FROM_BOTTOM,
		"role": "panel",
		"edgeRole": "edge",
		"radius": ROUND,
		"padding": Vector2(14.0, 8.0),
		"child": {
			"kind": "row",
			"name": "captureToastRow",
			"gap": 8,
			"crossAlign": "centre",
		},
	})
	if holder == null:
		return
	add_child(holder)
	_toast = _parts.get("captureToast")
	_toast_row = _parts.get("captureToastRow")
	holder.visible = false


func _show_capture_toast(kind: String) -> void:
	if _toast_row == null or _toast == null:
		return
	var children := _toast_children(kind)
	for existing in _toast_row.get_children():
		_toast_row.remove_child(existing)
		existing.queue_free()
	for description in children:
		var built := _build(description)
		if built != null:
			_toast_row.add_child(built)
	var holder := _toast.get_parent()
	if holder is CanvasItem:
		(holder as CanvasItem).visible = not children.is_empty()
	_toast_generation += 1
	var generation := _toast_generation
	if children.is_empty() or get_tree() == null:
		return
	var timer := get_tree().create_timer(HINT_SECONDS, true)
	timer.timeout.connect(func() -> void:
		if generation != _toast_generation:
			return
		_show_capture_toast("")
	)


func _toast_children(kind: String) -> Array:
	match kind:
		"keys":
			# Only the keys that are this layer's here: a key the game binds is
			# the game's.
			var keys: Array = []
			if _key_is_ours(KEY_F10):
				keys.append_array([_keycap("F10"), _toast_words("screenshot", "text", "")])
			if _key_is_ours(STOP_KEY):
				keys.append_array([_keycap("F8"), _toast_words("stop", "text", "")])
			return keys
		"shot":
			return [
				_toast_icon("view"),
				_toast_words("Screenshot saved", "text", "medium"),
			]
		"failed":
			return [
				_toast_icon("alert"),
				_toast_words("Couldn't save", "text", "medium"),
			]
	return []


func _toast_icon(icon: String) -> Dictionary:
	return {"kind": "icon", "svg": ICONS[icon], "side": 16.0, "role": "text"}


func _toast_words(words: String, role: String, weight: String) -> Dictionary:
	var described := {"kind": "text", "text": words, "role": role, "textSize": 12}
	if not weight.is_empty():
		described["weight"] = weight
	return described


## Shown once per project, the first time a creator plays it.
func _teach_capture_keys() -> void:
	if bool(_taught.get(TEACHING_CAPTURE_KEYS, false)):
		return
	_taught[TEACHING_CAPTURE_KEYS] = true
	_write_teaching()
	_show_capture_toast("keys")


## A missing or unreadable record is a creator who has been taught nothing yet.
func _read_teaching() -> void:
	if not FileAccess.file_exists(TEACHING_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(TEACHING_PATH))
	if parsed is Dictionary and (parsed as Dictionary).get("schemaVersion", "") == TEACHING_SCHEMA:
		var shown: Variant = (parsed as Dictionary).get("shown", {})
		if shown is Dictionary:
			_taught = shown as Dictionary


## Everything the record already held is written back with it: the builder's
## own lessons are in the same file.
func _write_teaching() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.flockbay"))
	var file := FileAccess.open(TEACHING_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"schemaVersion": TEACHING_SCHEMA,
		"shown": _taught,
	}, "\t"))
	file.close()


## ---- F10 --------------------------------------------------------------------


func _take_screenshot() -> void:
	if _capture_busy:
		return
	var view := get_viewport()
	var camera: Camera3D = view.get_camera_3d() if view != null else null
	if camera == null or not is_instance_valid(camera):
		_show_capture_toast("failed")
		return
	_capture_busy = true
	var booth := _attach_booth(camera)
	var tree := get_tree()
	if tree != null:
		await tree.process_frame
		await tree.process_frame
	await RenderingServer.frame_post_draw
	var image := _finish_booth(booth)
	var ok := image != null and image.save_png(_next_screenshot_path()) == OK
	_capture_busy = false
	_show_capture_toast("shot" if ok else "failed")


## Pictures, then Captures. Documents where a system names no Pictures folder.
static func _capture_folder() -> String:
	var pictures := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if pictures.is_empty():
		pictures = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	var at := pictures.path_join(CAPTURE_FOLDER_NAME)
	DirAccess.make_dir_recursive_absolute(at)
	return at


static func _stamp() -> String:
	var now := Time.get_datetime_dict_from_system()
	return "%04d-%02d-%02d %02d%02d%02d" % [
		int(now.year), int(now.month), int(now.day),
		int(now.hour), int(now.minute), int(now.second),
	]


## A name nobody has used: a second picture in the same second gets `-2`.
static func _next_screenshot_path() -> String:
	var mark := _stamp()
	var at := _capture_folder()
	var path := at.path_join("Screenshot %s.png" % mark)
	var n := 2
	while FileAccess.file_exists(path):
		path = at.path_join("Screenshot %s-%d.png" % [mark, n])
		n += 1
	return path


## A viewport that shares the world's 3D and draws no canvas at all, looking
## through a copy of the camera Play is looking through. The window's own
## texture would carry every CanvasLayer: this layer, the game's HUD, anything.
func _attach_booth(camera: Camera3D) -> SubViewport:
	var booth := SubViewport.new()
	booth.name = "CaptureBooth"
	var view := get_viewport()
	var size := view.get_visible_rect().size if view != null else Vector2(1280, 720)
	booth.size = Vector2i(maxi(int(size.x), 1), maxi(int(size.y), 1))
	if view != null and view.world_3d != null:
		booth.world_3d = view.world_3d
	booth.transparent_bg = false
	booth.handle_input_locally = false
	booth.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	booth.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	var copy := Camera3D.new()
	copy.name = "CaptureCamera"
	copy.current = true
	booth.add_child(copy)
	add_child(booth)
	if camera != null and is_instance_valid(camera) and camera.is_inside_tree():
		copy.global_transform = camera.global_transform
		copy.fov = camera.fov
		copy.near = camera.near
		copy.far = camera.far
		copy.keep_aspect = camera.keep_aspect
		copy.projection = camera.projection
		copy.size = camera.size
		copy.h_offset = camera.h_offset
		copy.v_offset = camera.v_offset
		if camera.attributes != null:
			copy.attributes = camera.attributes
		if camera.environment != null:
			copy.environment = camera.environment
	return booth


static func _finish_booth(booth: SubViewport) -> Image:
	var picture: Image = null
	if booth != null and is_instance_valid(booth):
		var texture := booth.get_texture()
		if texture != null and texture.get_width() > 0 and texture.get_height() > 0:
			var image := texture.get_image()
			if image != null:
				picture = image.duplicate()
		booth.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var parent := booth.get_parent()
		if parent != null:
			parent.remove_child(booth)
		booth.queue_free()
	return picture


## ---- F3 --------------------------------------------------------------------


func _build_fps() -> void:
	_fps_panel = PanelContainer.new()
	_fps_panel.name = "fpsPanel"
	_fps_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_fps_panel.offset_left = 12.0
	_fps_panel.offset_top = 12.0
	var style := StyleBoxFlat.new()
	style.bg_color = _color("panel")
	style.border_color = _color("edge")
	style.shadow_color = _color("shadow")
	style.shadow_size = 0
	style.set_corner_radius_all(6)
	style.set_content_margin_all(8)
	_fps_panel.add_theme_stylebox_override("panel", style)
	_fps_label = Label.new()
	_fps_label.name = "fpsLabel"
	_fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_label.add_theme_color_override("font_color", _color("text"))
	_fps_label.add_theme_color_override("font_outline_color", _color("shadow"))
	_fps_label.add_theme_constant_override("outline_size", 4)
	_fps_label.add_theme_font_size_override("font_size", 13)
	_fps_label.text = "0 fps"
	_fps_panel.add_child(_fps_label)
	add_child(_fps_panel)
	_fps_on = FileAccess.file_exists(FPS_FLAG_PATH)
	_apply_fps()


func _apply_fps() -> void:
	if _fps_panel != null and is_instance_valid(_fps_panel):
		_fps_panel.visible = _fps_on
	if _fps_on:
		# Switched on and never off: a game may time its own rendering on the
		# same viewport, and Godot keeps one switch per viewport.
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
		_fps_window = 0.0
		_fps_frames = 0
		_fps_avg_ms = 0.0
		_fps_cpu_sum = 0.0
		_fps_gpu_sum = 0.0
		_fps_capped_by = _fps_cap()
		_fps_cost = ""


func _count_frames(delta: float) -> void:
	if not _fps_on or _fps_label == null:
		return
	var viewport := get_viewport().get_viewport_rid()
	_fps_cpu_sum += RenderingServer.viewport_get_measured_render_time_cpu(viewport) \
			+ RenderingServer.get_frame_setup_time_cpu()
	_fps_gpu_sum += RenderingServer.viewport_get_measured_render_time_gpu(viewport)
	_fps_window += delta
	_fps_frames += 1
	if _fps_window >= 1.0:
		_fps_avg_ms = (_fps_window / float(_fps_frames)) * 1000.0
		_fps_capped_by = _fps_cap()
		_fps_cost = "render CPU %.1f ms · GPU %.1f ms" % [
			_fps_cpu_sum / float(_fps_frames),
			_fps_gpu_sum / float(_fps_frames),
		]
		_fps_window = 0.0
		_fps_frames = 0
		_fps_cpu_sum = 0.0
		_fps_gpu_sum = 0.0
	var text := "%d fps\n%.1f ms\navg %.1f ms\n%s" % [
		Engine.get_frames_per_second(),
		delta * 1000.0,
		_fps_avg_ms,
		_fps_capped_by,
	]
	if _fps_cost != "":
		text += "\n" + _fps_cost
	_fps_label.text = text


## What sets the ceiling on the rate: the vsync mode, the refresh rate of the
## screen the game is on when the OS reports one, and `max_fps` when set.
func _fps_cap() -> String:
	var parts := PackedStringArray()
	parts.append(_vsync_words(DisplayServer.window_get_vsync_mode()))
	var refresh := DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen())
	if refresh > 0.0:
		parts.append("%d Hz" % roundi(refresh))
	if Engine.max_fps > 0:
		parts.append("max_fps %d" % Engine.max_fps)
	return " · ".join(parts)


static func _vsync_words(mode: DisplayServer.VSyncMode) -> String:
	match mode:
		DisplayServer.VSYNC_DISABLED:
			return "vsync off"
		DisplayServer.VSYNC_ADAPTIVE:
			return "adaptive vsync"
		DisplayServer.VSYNC_MAILBOX:
			return "mailbox vsync"
	return "vsync on"


## ---- This run's seed --------------------------------------------------------


## Seeds the global generator with the seed the run was started with, if any.
## A value that is not a whole number seeds nothing and says so.
func _seed_the_run() -> void:
	var said := OS.get_environment(RUN_SEED_ENVIRONMENT).strip_edges()
	if said.is_empty():
		return
	if not said.is_valid_int():
		print("Flockbay Play: this run's seed \"%s\" is not a whole number, so the run is not seeded." % said)
		return
	seed(said.to_int())
	print("%s%d." % [RUN_SEED_PREFIX, said.to_int()])


## ---- Record and replay -------------------------------------------------------


## Starts the recording or the replay the run was started with, if any.
func _begin_recording_or_replay() -> void:
	var record := OS.get_environment(RECORD_ENVIRONMENT).strip_edges()
	if not record.is_empty() and not _headless:
		_recording = record
		get_tree().physics_frame.connect(_count_recorded_tick)
		print("%srecording \"%s\" to %s/%s.json." % [REPLAY_PREFIX, record, RECORDINGS_FOLDER.trim_prefix("res://"), record])
	var replay := OS.get_environment(REPLAY_ENVIRONMENT).strip_edges()
	if replay.is_empty():
		return
	var text := FileAccess.get_file_as_string(replay)
	var kept: Variant = JSON.parse_string(text) if not text.is_empty() else null
	if not (kept is Dictionary) or not ((kept as Dictionary).get("events") is Array):
		print("%sthe replay %s could not be read, so nothing was replayed." % [REPLAY_PREFIX, replay])
		return
	_replay = str((kept as Dictionary).get("name", replay.get_file().get_basename()))
	_replay_events = kept["events"]
	print("%sreplaying \"%s\": %d events over %d ticks." % [REPLAY_PREFIX, _replay, _replay_events.size(), int(kept.get("ticks", 0))])
	_check_the_replay(kept)
	get_tree().physics_frame.connect(_replay_tick)
	_replay_tick_end = TickEnd.new()
	add_child(_replay_tick_end)
	_replay_tick_end.ended.connect(_replay_tick_ended)


## A replay of a tester's session names a check: the playtest recorder's
## script, the folder it writes into and the tick of the tester's moment. It
## is made here, as this layer's child, before the first tick, so it counts
## the same ticks the replay does and writes this run's timeline beside the
## tester's. One that cannot be loaded leaves the replay unchecked and says so.
func _check_the_replay(kept: Dictionary) -> void:
	var check: Variant = kept.get("check")
	if not (check is Dictionary):
		return
	var script_path := str((check as Dictionary).get("recorder", ""))
	var script: Variant = load(script_path) if not script_path.is_empty() else null
	var checker: Object = (script as GDScript).new() if script is GDScript else null
	if checker == null or not (checker is Node) or not checker.has_method("check"):
		print("%sthe replay's check %s could not be loaded, so this replay is not checked." % [REPLAY_PREFIX, script_path])
		return
	var node := checker as Node
	node.name = "FlockbayPlaytestCheck"
	node.call("check", str((check as Dictionary).get("dir", "")), int((check as Dictionary).get("until", -1)))
	add_child(node)
	print("%schecking the replay against the tester's session up to tick %d." % [REPLAY_PREFIX, int((check as Dictionary).get("until", -1))])


## Keeps a person's event in the recording, or ends a replay a person
## pressed into. An agent's or a replay's event (the mark) and this layer's own
## keys are not the person's play.
func _keep_or_stop_for(event: InputEvent) -> void:
	if event.has_meta(AGENT_INPUT_MARK):
		return
	if not _replay.is_empty() and event.is_pressed() and not event.is_echo() \
			and (event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton):
		var what := OS.get_keycode_string((event as InputEventKey).get_physical_keycode_with_modifiers()) if event is InputEventKey else "the mouse" if event is InputEventMouseButton else "a gamepad button"
		_end_replay("stopped at tick %d: a person pressed %s, so everything it held was let go" % [_replay_ticks, what])
	if _recording.is_empty():
		return
	if event is InputEventKey and (event as InputEventKey).keycode in SHELL_KEYS and _key_is_ours((event as InputEventKey).keycode):
		return
	# A playtester's typing into the game's text fields is theirs, not the
	# creator's: a playtest's recording leaves those keys out.
	if event is InputEventKey and _playtest_recorder() != null:
		var focus := get_viewport().gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit:
			return
	var kept := _event_to(event)
	if not kept.is_empty():
		_recorded.append([_recorded_ticks, kept])


## A physics tick the game ran while recording: a paused tree's physics does
## not step, so it does not count. Saved every second.
func _count_recorded_tick() -> void:
	if get_tree().paused:
		return
	_recorded_ticks += 1
	if _recorded_ticks % RECORDING_WRITE_EVERY_TICKS == 0:
		_save_recording()


## Writes the recording so far, whole, through a file beside it.
func _save_recording() -> void:
	if _recording.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(RECORDINGS_FOLDER))
	var path := "%s/%s.json" % [RECORDINGS_FOLDER, _recording]
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return
	var seed_said := OS.get_environment(RUN_SEED_ENVIRONMENT).strip_edges()
	file.store_string(JSON.stringify({
		"schemaVersion": RECORDING_SCHEMA,
		"name": _recording,
		"seed": seed_said.to_int() if seed_said.is_valid_int() else null,
		"fixedFps": _fixed_fps(),
		"tps": Engine.physics_ticks_per_second,
		"ticks": _recorded_ticks,
		"events": _recorded,
	}))
	file.close()
	DirAccess.rename_absolute(ProjectSettings.globalize_path(path + ".tmp"), ProjectSettings.globalize_path(path))


## The fixed step this run was started with, or null. Godot takes its own
## --fixed-fps out of OS.get_cmdline_args(), so the app names it again on the
## spawn.
static func _fixed_fps() -> Variant:
	var said := OS.get_environment(FIXED_FPS_ENVIRONMENT).strip_edges()
	return said.to_int() if said.is_valid_int() else null


## A physics tick begins: whether it counts, and on the first that does, the
## events kept before any tick ran.
func _replay_tick() -> void:
	if _replay.is_empty():
		return
	_replay_tick_counts = not get_tree().paused
	if _replay_tick_counts and not _replay_opened:
		_replay_opened = true
		_send_replayed()
		_end_replay_when_played()


## A physics tick's nodes are done: the events kept at the next tick go in
## now, before it begins.
func _replay_tick_ended() -> void:
	if _replay.is_empty() or not _replay_tick_counts:
		return
	_replay_tick_counts = false
	_replay_ticks += 1
	_send_replayed()
	_end_replay_when_played()


## Ends the replay once every event has gone in, and says by which tick:
## the tick the last one is read on, counted from 1.
func _end_replay_when_played() -> void:
	if _replay_next >= _replay_events.size():
		_end_replay("ended: all %d events played by tick %d" % [_replay_events.size(), _replay_ticks + 1])


## Sends the replay's events kept at or before the tick about to run.
func _send_replayed() -> void:
	var sent := false
	while _replay_next < _replay_events.size():
		var entry: Variant = _replay_events[_replay_next]
		if not (entry is Array) or (entry as Array).size() < 2 or int(entry[0]) > _replay_ticks:
			break
		_replay_next += 1
		var event := _event_from(entry[1])
		if event == null:
			continue
		event.set_meta(AGENT_INPUT_MARK, true)
		_track_replayed(event)
		Input.parse_input_event(event)
		sent = true
	if sent:
		Input.flush_buffered_events()


## Remembers what a replayed press holds down until its release goes in.
func _track_replayed(event: InputEvent) -> void:
	var key := ""
	if event is InputEventKey:
		key = "key:%d" % (event as InputEventKey).physical_keycode
	elif event is InputEventMouseButton:
		key = "mouse:%d" % (event as InputEventMouseButton).button_index
	elif event is InputEventJoypadButton:
		key = "pad:%d" % (event as InputEventJoypadButton).button_index
	elif event is InputEventJoypadMotion:
		key = "axis:%d" % (event as InputEventJoypadMotion).axis
	if key.is_empty():
		return
	var down := event.is_pressed() if not (event is InputEventJoypadMotion) else absf((event as InputEventJoypadMotion).axis_value) > 0.0
	if down:
		_replay_held[key] = event
	else:
		_replay_held.erase(key)


## Ends the replay, lets go of what it held, and says how it ended.
func _end_replay(how: String) -> void:
	if _replay.is_empty():
		return
	for key in _replay_held:
		var release: InputEvent = (_replay_held[key] as InputEvent).duplicate()
		if release is InputEventJoypadMotion:
			(release as InputEventJoypadMotion).axis_value = 0.0
		else:
			release.set("pressed", false)
		release.set_meta(AGENT_INPUT_MARK, true)
		Input.parse_input_event(release)
	if not _replay_held.is_empty():
		Input.flush_buffered_events()
	_replay_held.clear()
	print("%sreplay \"%s\" %s." % [REPLAY_PREFIX, _replay, how])
	if get_tree() != null and get_tree().physics_frame.is_connected(_replay_tick):
		get_tree().physics_frame.disconnect(_replay_tick)
	if _replay_tick_end != null:
		_replay_tick_end.queue_free()
		_replay_tick_end = null
	_replay = ""


## An event as a recording keeps it, or {} for one it does not.
static func _event_to(event: InputEvent) -> Dictionary:
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.echo:
			return {}
		return {"t": "key", "keycode": key.keycode, "physical": key.physical_keycode, "unicode": key.unicode, "pressed": key.pressed, "shift": key.shift_pressed, "ctrl": key.ctrl_pressed, "alt": key.alt_pressed}
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		return {"t": "button", "index": button.button_index, "pressed": button.pressed, "x": button.position.x, "y": button.position.y}
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		return {"t": "motion", "x": motion.position.x, "y": motion.position.y, "rx": motion.relative.x, "ry": motion.relative.y}
	if event is InputEventJoypadButton:
		var pad := event as InputEventJoypadButton
		return {"t": "pad", "index": pad.button_index, "pressed": pad.pressed}
	if event is InputEventJoypadMotion:
		var axis := event as InputEventJoypadMotion
		return {"t": "axis", "axis": axis.axis, "value": axis.axis_value}
	return {}


## The event a recording kept, or null for one this build does not know.
static func _event_from(kept: Variant) -> InputEvent:
	if not (kept is Dictionary):
		return null
	match str(kept.get("t", "")):
		"key":
			var key := InputEventKey.new()
			key.keycode = int(kept.get("keycode", 0)) as Key
			key.physical_keycode = int(kept.get("physical", 0)) as Key
			key.unicode = int(kept.get("unicode", 0))
			key.pressed = bool(kept.get("pressed", false))
			key.shift_pressed = bool(kept.get("shift", false))
			key.ctrl_pressed = bool(kept.get("ctrl", false))
			key.alt_pressed = bool(kept.get("alt", false))
			return key
		"button":
			var button := InputEventMouseButton.new()
			button.button_index = int(kept.get("index", 1)) as MouseButton
			button.pressed = bool(kept.get("pressed", false))
			button.position = Vector2(float(kept.get("x", 0.0)), float(kept.get("y", 0.0)))
			button.global_position = button.position
			return button
		"motion":
			var motion := InputEventMouseMotion.new()
			motion.position = Vector2(float(kept.get("x", 0.0)), float(kept.get("y", 0.0)))
			motion.global_position = motion.position
			motion.relative = Vector2(float(kept.get("rx", 0.0)), float(kept.get("ry", 0.0)))
			return motion
		"pad":
			var pad := InputEventJoypadButton.new()
			pad.button_index = int(kept.get("index", 0)) as JoyButton
			pad.pressed = bool(kept.get("pressed", false))
			return pad
		"axis":
			var axis := InputEventJoypadMotion.new()
			axis.axis = int(kept.get("axis", 0)) as JoyAxis
			axis.axis_value = float(kept.get("value", 0.0))
			return axis
	return null


## ---- This run's render size and vsync --------------------------------------


## Puts on the render size and vsync the app named on this run's spawn, if it
## named any. A size it cannot read is not put on, and the line below then
## says the run renders at the Game screen's size.
func _take_the_runs_settings() -> void:
	_asked_render_size = _render_size_said(OS.get_environment(RENDER_SIZE_ENVIRONMENT))
	match OS.get_environment(VSYNC_ENVIRONMENT).strip_edges().to_lower():
		"off":
			_vsync_asked = true
			_asked_vsync = DisplayServer.VSYNC_DISABLED
		"on":
			_vsync_asked = true
			_asked_vsync = DisplayServer.VSYNC_ENABLED
	if _vsync_asked:
		DisplayServer.window_set_vsync_mode(_asked_vsync)
	_hold_the_render_size()


## `<width>x<height>` as a size, or zero when it is not two whole numbers
## above zero.
static func _render_size_said(said: String) -> Vector2i:
	var sides := said.strip_edges().to_lower().split("x")
	if sides.size() != 2 or not sides[0].is_valid_int() or not sides[1].is_valid_int():
		return Vector2i.ZERO
	var asked := Vector2i(sides[0].to_int(), sides[1].to_int())
	if asked.x <= 0 or asked.y <= 0:
		return Vector2i.ZERO
	return asked


## The root viewport renders exactly the asked size, scaled into the window.
func _hold_the_render_size() -> void:
	if _asked_render_size == Vector2i.ZERO:
		return
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	var root := tree.root
	if _own_stretch.is_empty():
		_own_stretch = [root.content_scale_mode, root.content_scale_size, root.content_scale_factor]
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	root.content_scale_stretch = Window.CONTENT_SCALE_STRETCH_FRACTIONAL
	root.content_scale_factor = 1.0
	root.content_scale_size = _asked_render_size


func _say_what_the_run_renders_when_due() -> void:
	if _renders_said_in < 0:
		return
	_renders_said_in -= 1
	if _renders_said_in > 0:
		return
	_renders_said_in = -1
	_say_what_the_run_renders()


## Once per run, on stdout: the pixels the root viewport renders, the Game
## screen they are shown in, the 3D resolution scale when it is not 1, and the
## vsync mode, each read back from the engine, and which of them this run was
## started with.
func _say_what_the_run_renders() -> void:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	var root := tree.root
	var renders := _rendered_size(root)
	var screen := root.size
	var said := RUN_RENDERS_PREFIX + "%dx%d" % [renders.x, renders.y]
	if _asked_render_size != Vector2i.ZERO:
		if renders == _asked_render_size:
			said += " (asked for this run)"
		else:
			said += " (this run asked for %dx%d)" % [_asked_render_size.x, _asked_render_size.y]
	if renders == screen:
		said += ", the Game screen's size"
	else:
		said += " in the %dx%d Game screen" % [screen.x, screen.y]
	said += _layout_words(renders)
	if not is_equal_approx(root.scaling_3d_scale, 1.0):
		said += ", 3D at %.2f of that (scaling_3d_scale)" % root.scaling_3d_scale
	var vsync := DisplayServer.window_get_vsync_mode()
	said += "; " + _vsync_words(vsync)
	if _vsync_asked:
		if vsync == _asked_vsync:
			said += " (asked for this run)"
		else:
			said += " (this run asked for %s; the display driver gave this)" % _vsync_words(_asked_vsync)
	print(said + ".")


## How the run lays its 2D and UI out, when a render size this run holds puts
## them at another size than the game's own stretch does: the design size
## (over the stretch scale) of a canvas_items or viewport game, or the stretch
## scale of a game with stretch disabled. Empty otherwise.
func _layout_words(renders: Vector2i) -> String:
	if _asked_render_size == Vector2i.ZERO or _own_stretch.is_empty():
		return ""
	var factor := maxf(float(_own_stretch[2]), 0.001)
	var design := Vector2i((Vector2(_own_stretch[1]) / factor).round())
	var modes := {Window.CONTENT_SCALE_MODE_CANVAS_ITEMS: "canvas_items", Window.CONTENT_SCALE_MODE_VIEWPORT: "viewport"}
	if modes.has(_own_stretch[0]) and design.x > 0 and design.y > 0:
		if design == renders:
			return ""
		return ", its 2D and UI laid out at %dx%d rather than at its %dx%d design size (stretch mode %s)" % [renders.x, renders.y, design.x, design.y, modes[_own_stretch[0]]]
	if not is_equal_approx(factor, 1.0):
		return ", its 2D and UI laid out at scale 1 rather than at its stretch scale of %s" % snappedf(factor, 0.01)
	return ""


## The pixels the root renders its frame at, read off its render target where
## the renderer has one and off the drawn image where it does not.
static func _rendered_size(root: Window) -> Vector2i:
	var texture := root.get_texture()
	if texture == null:
		return Vector2i.ZERO
	var device: Object = RenderingServer.get_rendering_device()
	if device != null and device.has_method("texture_get_format"):
		var target: RID = RenderingServer.texture_get_rd_texture(texture.get_rid())
		if target.is_valid():
			var format: Object = device.call("texture_get_format", target)
			if format != null:
				return Vector2i(int(format.get("width")), int(format.get("height")))
	var image := texture.get_image()
	return image.get_size() if image != null and not image.is_empty() else Vector2i(texture.get_size())


## ---- What the run loaded -----------------------------------------------------


## Writes what the run loaded, a frame after the world came up, when the app
## asked for it. The scene is the one the world came up with: one the game
## changes to afterwards is not it.
func _say_what_the_run_loaded_when_asked() -> void:
	var nonce := OS.get_environment(SCENE_READBACK_ENVIRONMENT).strip_edges()
	if nonce.is_empty():
		return
	var tree := get_tree()
	var scene_path := tree.current_scene.scene_file_path
	await tree.process_frame
	var readback := {
		"schemaVersion": SCENE_READBACK_SCHEMA,
		"nonce": nonce,
		"scenePath": scene_path,
		"sceneSha256": FileAccess.get_sha256(scene_path),
		"loaded": true,
		"instantiated": true,
		# Off the running engine rather than the project's settings: what the
		# file declares and what the run renders with can differ.
		"renderingMethod": _engine_says("get_current_rendering_method"),
		"renderingDriver": _engine_says("get_current_rendering_driver_name"),
		"duplicateCapabilityMounts": _duplicate_capability_mounts(),
		"dependencyResolution": _dependency_resolution(scene_path),
	}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.flockbay"))
	var written := ProjectSettings.globalize_path(SCENE_READBACK_PATH)
	var writing := written + ".writing"
	var file := FileAccess.open(writing, FileAccess.WRITE)
	if file == null:
		printerr("Flockbay Play could not write what this run loaded: " + error_string(FileAccess.get_open_error()))
		return
	file.store_string(JSON.stringify(readback))
	file.close()
	var renamed := DirAccess.rename_absolute(writing, written)
	if renamed != OK:
		printerr("Flockbay Play could not write what this run loaded: " + error_string(renamed))


## What the running engine says of how it renders. Godot 4.4 and later answer
## on RenderingServer; an earlier engine has no way to say, and the answer is
## empty. Asked by name so the script still parses there.
func _engine_says(method: String) -> String:
	if RenderingServer.has_method(method):
		return str(RenderingServer.call(method))
	return ""


## A capability scene standing at two node paths is a fact, not an inference:
## the world is running two of it. The capability host is an autoload, so once
## the world has run a frame the tree holds every capability it mounts, however
## it was mounted.
func _duplicate_capability_mounts() -> Array:
	var mounts := {}
	var pending: Array[Node] = [get_tree().root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if node.scene_file_path.begins_with(STAGE_CAPABILITY_ROOT):
			if not mounts.has(node.scene_file_path):
				mounts[node.scene_file_path] = []
			mounts[node.scene_file_path].append(String(node.get_path()))
		for child in node.get_children():
			pending.append(child)
	var duplicates := []
	var scenes := mounts.keys()
	scenes.sort()
	for scene in scenes:
		var node_paths: Array = mounts[scene]
		if node_paths.size() > 1:
			node_paths.sort()
			duplicates.append({
				"scene": scene,
				"mountCount": node_paths.size(),
				"nodePaths": node_paths,
			})
	return duplicates


## A dependency the engine cannot produce is a soft failure: Godot leaves the
## slot null and plays the scene all the same, so a scene that loaded says
## nothing about whether the creator's art is there. This walks what the world
## itself declares it needs, from every scene standing in the tree (autoloads
## and instanced sub-scenes are not always named by the main scene), and asks
## the engine to produce each reference. Reported, never enforced.
func _dependency_resolution(scene_path: String) -> Dictionary:
	var seen := {}
	var pending := []
	for path in _standing_scene_paths() + [scene_path]:
		if not seen.has(path):
			seen[path] = true
			pending.append(path)
	var unresolved := {}
	var uncompiled := {}
	var scanned := 0
	var complete := true
	while not pending.is_empty():
		var declarer: String = pending.pop_back()
		for reference in ResourceLoader.get_dependencies(declarer):
			if scanned >= DEPENDENCY_WALK_LIMIT:
				# Zero and "stopped looking" are different facts.
				complete = false
				pending.clear()
				break
			scanned += 1
			var resolved := _resolve_reference(reference)
			if resolved.is_empty():
				unresolved[reference] = true
				continue
			var resource_path: String = resolved[0]
			if seen.has(resource_path):
				continue
			seen[resource_path] = true
			var resource: Resource = resolved[1]
			# A script that does not compile loads as an empty one rather than
			# as null, so the engine's own "can this run" is the only signal.
			if resource is Script and not (resource as Script).can_instantiate():
				uncompiled[resource_path] = true
			pending.append(resource_path)
	return {
		"scanned": scanned,
		"complete": complete,
		"unresolved": unresolved.size(),
		"unresolvedReferences": _capped(unresolved.keys()),
		"uncompiledScripts": uncompiled.size(),
		"uncompiledScriptPaths": _capped(uncompiled.keys()),
	}


## `get_dependencies` hands back the engine's own reference encoding: the
## primary reference first, then an optional type and a fallback path, "::"
## separated. The loader falls back to the path when a uid no longer maps, so a
## reference has failed only when no form of it produces a resource. A form
## the engine says does not exist is not loaded, so the run's log carries no
## error of this walk's for it; one that exists can still fail to load (an
## asset whose import artifact is gone), so existing is not enough.
func _resolve_reference(reference: String) -> Array:
	for form in reference.split("::", false):
		if not _form_exists(form):
			continue
		var resource := ResourceLoader.load(form, "", ResourceLoader.CACHE_MODE_REUSE)
		if resource != null:
			return [form, resource]
	return []


## A uid is asked of the uid table, which answers an unknown one quietly;
## `ResourceLoader.exists` logs an error for it.
static func _form_exists(form: String) -> bool:
	if form.begins_with("uid://"):
		var id := ResourceUID.text_to_id(form)
		return id != ResourceUID.INVALID_ID and ResourceUID.has_id(id)
	return ResourceLoader.exists(form)


func _standing_scene_paths() -> Array:
	var paths := {}
	var pending: Array[Node] = [get_tree().root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if not node.scene_file_path.is_empty():
			paths[node.scene_file_path] = true
		for child in node.get_children():
			pending.append(child)
	return paths.keys()


static func _capped(values: Array) -> Array:
	values.sort()
	return values.slice(0, DEPENDENCY_REPORT_LIMIT)


## ---- People ----------------------------------------------------------------


## Every person who enters the tree gets the knobs the creator saved for them,
## through their own port's setter, in the order they were saved. A person with
## nothing saved is left as built. The file is read once, as Play starts; when
## it names nobody, nothing listens.
func _listen_for_people() -> void:
	_people_saved = _read_people_settings()
	if _people_saved.is_empty():
		return
	for who: String in _people_saved:
		_people_names[StringName(who.get_file())] = true
	var tree := get_tree()
	tree.node_added.connect(_on_node_added_for_people)
	# Whoever entered before this layer did (the capability host is mounted
	# ahead of it).
	for name: StringName in _people_names:
		for node in tree.root.find_children(String(name), "", true, false):
			_wait_for_person(node)


static func _read_people_settings() -> Dictionary:
	if not FileAccess.file_exists(PEOPLE_SETTINGS_LOCATOR):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PEOPLE_SETTINGS_LOCATOR))
	if not (parsed is Dictionary):
		return {}
	if String((parsed as Dictionary).get("schema", "")) != PEOPLE_SETTINGS_SCHEMA:
		return {}
	var people: Variant = (parsed as Dictionary).get("people", {})
	if not (people is Dictionary):
		return {}
	var saved := {}
	for who: Variant in (people as Dictionary):
		var knobs: Variant = (people as Dictionary)[who]
		if knobs is Dictionary and not (knobs as Dictionary).is_empty():
			saved[String(who)] = knobs
	return saved


func _on_node_added_for_people(node: Node) -> void:
	if _people_names.has(node.name):
		_wait_for_person(node)
	elif not _people_waiting.is_empty():
		# A person waiting for their tree may just have been given it.
		_look_at_waiting_people()


func _wait_for_person(node: Node) -> void:
	if not _people_waiting.has(node):
		_people_waiting.append(node)
	_look_at_waiting_people()


## Once a frame at most, after whatever added them has finished: a person who
## is given their port after they enter (the player does that to the person it
## spawns, in the same step) has it by then.
func _look_at_waiting_people() -> void:
	if _people_look_queued:
		return
	_people_look_queued = true
	_put_knobs_on_waiting_people.call_deferred()


func _put_knobs_on_waiting_people() -> void:
	_people_look_queued = false
	var still: Array = []
	for node: Variant in _people_waiting:
		if not is_instance_valid(node) or not (node as Node).is_inside_tree():
			continue
		if not _put_knobs_on(node as Node):
			still.append(node)
	_people_waiting = still


## True when the node is done with: its knobs are on it, it has none saved, or
## it is not a person. False while its port has no tree to answer for yet.
func _put_knobs_on(node: Node) -> bool:
	if not node.has_method("people_control_port"):
		return true
	var port: Variant = node.call("people_control_port")
	if not (port is Dictionary) or String((port as Dictionary).get("interfaceId", "")) != PEOPLE_PORT:
		return true
	if (port as Dictionary).get("available", true) == false:
		return false
	var saved: Variant = _people_saved.get(_person_id(node))
	if not (saved is Dictionary):
		return true
	var setter := String((port as Dictionary).get("set", ""))
	if setter.is_empty() or not node.has_method(setter):
		return true
	node.call(setter, saved)
	return true


## A person's path from the node under the tree's root that holds them.
func _person_id(node: Node) -> String:
	var root := get_tree().root
	var holder := node
	while holder.get_parent() != null and holder.get_parent() != root:
		holder = holder.get_parent()
	return String(node.name) if holder == node else String(holder.get_path_to(node))


## ---- Still views ------------------------------------------------------------


## A still somebody dropped in the builder is a thing in the world, not the
## player's camera, and not something Play draws. The camera Play looks through
## loses any Phantom Camera host left on it, and every builder mark on a still
## is hidden, including marks an older builder saved into the stills scene.
func _put_still_marks_away() -> void:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	var play := _play_camera()
	if play != null:
		for child in play.get_children():
			if _is_class(child, CAMERA_HOST_CLASS):
				play.remove_child(child)
				child.free()
	for node in _descendants(tree.root):
		if bool(node.get_meta(STILL_MARK_META, false)) and node is Node3D:
			(node as Node3D).visible = false


## The player's own camera, or else the first camera in the world.
func _play_camera() -> Camera3D:
	var tree := get_tree()
	if tree == null:
		return null
	for player in tree.get_nodes_in_group(LOCOMOTION_GROUP):
		if not is_instance_valid(player):
			continue
		for node in _descendants(player):
			if node is Camera3D:
				return node as Camera3D
	for node in _descendants(tree.root):
		if node is Camera3D:
			return node as Camera3D
	return null


func _is_class(node: Node, class_named: String) -> bool:
	if node.is_class(class_named):
		return true
	var script: Variant = node.get_script()
	if not (script is Script):
		return false
	# Script.get_global_name is Godot 4.3's; before it, the global class list.
	if (script as Script).has_method(&"get_global_name"):
		return str((script as Script).call(&"get_global_name")) == class_named
	for entry in ProjectSettings.get_global_class_list():
		if str(entry.get("path", "")) == (script as Script).resource_path:
			return str(entry.get("class", "")) == class_named
	return false


func _descendants(root: Node) -> Array[Node]:
	var found: Array[Node] = []
	if root == null:
		return found
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		found.append(node)
		for child in node.get_children():
			pending.append(child)
	return found


## ---- Drawing ----------------------------------------------------------------
##
## A description renderer cut to the kinds this layer draws: column, row,
## panel, text and icon. A description names roles and figures; every Control
## and StyleBox is made here.


func _build(description: Dictionary) -> Control:
	var built := _build_one(description)
	if built == null:
		return null
	if description.has("at"):
		return _anchored(built, description)
	return built


func _build_one(description: Dictionary) -> Control:
	match String(description.get("kind", "")):
		"column":
			return _stack(true, description)
		"row":
			return _stack(false, description)
		"panel":
			return _panel(description)
		"text":
			return _text(description)
		"icon":
			return _icon(description)
	return null


func _stack(vertical: bool, description: Dictionary) -> Control:
	var box: BoxContainer = VBoxContainer.new() if vertical else HBoxContainer.new()
	box.add_theme_constant_override("separation", int(description.get("gap", 0)))
	if description.has("align"):
		box.alignment = _alignment(String(description["align"]))
	_finish(box, description)
	var across: Variant = description.get("crossAlign", null)
	for child in description.get("children", []):
		var made := _build(child)
		if made == null:
			continue
		box.add_child(made)
		# Across the row rather than along it, so a keycap in a taller row keeps
		# its height.
		if across != null:
			var flag := _alignment_flag(String(across))
			if vertical:
				made.size_flags_horizontal = flag
			else:
				made.size_flags_vertical = flag
	return box


func _panel(description: Dictionary) -> Control:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = _color(description.get("role", "panel"))
	style.border_color = _color(description.get("edgeRole", "edge"))
	style.set_border_width_all(int(METRICS["borderWidth"]))
	_round(style, int(description.get("radius", METRICS["radiusPanel"])), panel)
	var pad: Variant = description.get("padding", METRICS["panelPadding"])
	if pad is Vector2:
		style.content_margin_left = (pad as Vector2).x
		style.content_margin_right = (pad as Vector2).x
		style.content_margin_top = (pad as Vector2).y
		style.content_margin_bottom = (pad as Vector2).y
	else:
		style.set_content_margin_all(int(pad))
	# The world behind is anybody's: a shadow keeps the edge readable over a
	# bright sky and a dark wood alike.
	style.shadow_color = _color("shadow")
	style.shadow_size = int(METRICS["shadowSize"])
	style.shadow_offset = Vector2(0, int(METRICS["shadowDrop"]))
	panel.add_theme_stylebox_override("panel", style)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_finish(panel, description)
	if description.has("child"):
		var inner := _build(description["child"])
		if inner != null:
			panel.add_child(inner)
	return panel


func _text(description: Dictionary) -> Control:
	var label := Label.new()
	label.text = String(description.get("text", ""))
	label.add_theme_color_override("font_color", _color(description.get("role", "text")))
	label.add_theme_font_size_override("font_size", _text_size(description))
	var face := _face(String(description.get("weight", "regular")))
	if face != null:
		label.add_theme_font_override("font", face)
	if description.has("align"):
		label.horizontal_alignment = _text_alignment(String(description["align"]))
	# A text told to fill has given up owning its width: it ends in an ellipsis
	# rather than widening the panel round it.
	if String(description.get("fill", "")) in ["across", "both"]:
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_finish(label, description)
	return label


func _round(style: StyleBoxFlat, radius: int, sized: Control) -> void:
	if radius < ROUND:
		style.set_corner_radius_all(radius)
		return
	var height := sized.custom_minimum_size.y if sized != null else 0.0
	style.set_corner_radius_all(int(height * 0.5) if height > 0.0 else ROUND)


func _icon(description: Dictionary) -> Control:
	var mark := TextureRect.new()
	var svg := String(description.get("svg", ""))
	var side := float(description.get("side", 18.0))
	if not svg.is_empty():
		var image := Image.new()
		if image.load_svg_from_string(svg, ICON_OVERSAMPLE) == OK:
			mark.texture = ImageTexture.create_from_image(image)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.custom_minimum_size = Vector2(side, side)
	mark.modulate = _color(description.get("role", "text"))
	_finish(mark, description)
	return mark


## What every kind shares: a name to find it by, a minimum size, and whether it
## fills the room its container gives it.
func _finish(control: Control, description: Dictionary) -> void:
	if description.has("name"):
		control.name = String(description["name"])
		_parts[String(description["name"])] = control
	if description.get("size") is Vector2:
		control.custom_minimum_size = description["size"] as Vector2
	if description.has("visible"):
		control.visible = bool(description["visible"])
	if description.has("fill"):
		var fill := String(description["fill"])
		if fill == "across" or fill == "both":
			control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			if not (description.get("size") is Vector2 and (description["size"] as Vector2).x > 0.0):
				control.custom_minimum_size.x = 0.0
		if fill == "down" or fill == "both":
			control.size_flags_vertical = Control.SIZE_EXPAND_FILL


## Held against an edge of the screen with a measured inset. The holder fills
## the screen, lets every click through, and the surface shrinks to its edge
## inside it.
func _anchored(control: Control, description: Dictionary) -> Control:
	var holder := MarginContainer.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.add_theme_constant_override("margin_left", int(description.get("fromLeft", 0)))
	holder.add_theme_constant_override("margin_right", int(description.get("fromRight", 0)))
	holder.add_theme_constant_override("margin_top", int(description.get("fromTop", 0)))
	holder.add_theme_constant_override("margin_bottom", int(description.get("fromBottom", 0)))
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(control)
	match String(description.get("at", "")):
		"bottom":
			control.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			control.size_flags_vertical = Control.SIZE_SHRINK_END
		"top":
			control.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			control.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_:
			control.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return holder


## A role this layer does not know draws magenta and says which, so a wrong
## name cannot ship looking plausible.
func _color(role: Variant) -> Color:
	var key := String(role) if role != null else ""
	if COLORS.has(key):
		return COLORS[key] as Color
	if key.ends_with("Role"):
		return _color(key.trim_suffix("Role"))
	push_error("flockbay_play_shell_colour_role_unknown:%s" % key)
	return Color.MAGENTA


func _text_size(description: Dictionary) -> int:
	if description.get("textSize") is int:
		return int(description["textSize"])
	return int(METRICS["labelSize"] if String(description.get("scale", "")) == "label" else METRICS["textSize"])


## Read once. A missing font is not a reason to draw nothing: Godot's own face
## renders every one of these strings, only less well.
func _load_faces() -> void:
	var script := get_script() as Script
	if script == null:
		return
	var font := FontFile.new()
	if font.load_dynamic_font(script.resource_path.get_base_dir().path_join(FONT_FILE)) != OK:
		return
	for weight in FONT_WEIGHTS:
		var face := FontVariation.new()
		face.base_font = font
		face.variation_opentype = {"wght": FONT_WEIGHTS[weight]}
		_faces[weight] = face


func _face(weight: String) -> Font:
	if _faces.has(weight):
		return _faces[weight] as Font
	if _faces.has("regular"):
		return _faces["regular"] as Font
	return null


func _alignment(name: String) -> int:
	match name:
		"centre", "center":
			return BoxContainer.ALIGNMENT_CENTER
		"end", "right", "bottom":
			return BoxContainer.ALIGNMENT_END
	return BoxContainer.ALIGNMENT_BEGIN


func _alignment_flag(name: String) -> int:
	match name:
		"centre", "center":
			return Control.SIZE_SHRINK_CENTER
		"end":
			return Control.SIZE_SHRINK_END
		"fill":
			return Control.SIZE_FILL
	return Control.SIZE_SHRINK_BEGIN


func _text_alignment(name: String) -> int:
	match name:
		"centre", "center":
			return HORIZONTAL_ALIGNMENT_CENTER
		"end", "right":
			return HORIZONTAL_ALIGNMENT_RIGHT
	return HORIZONTAL_ALIGNMENT_LEFT


## Says when a physics tick's nodes are done: it processes after every other
## node, paused or not, and `ended` is that moment.
class TickEnd:
	extends Node

	signal ended

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_physics_priority = 0x7fffffff

	func _physics_process(_delta: float) -> void:
		ended.emit()
