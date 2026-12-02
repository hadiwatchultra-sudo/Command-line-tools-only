@tool
extends RefCounted
## The words the editor plugin says, and the app wherever it says the same
## thing. Generated from TEXT.editorHost (app/sources/text/editorHost.ts) by
## node app/scripts/generate-editor-host-text.mjs. Do not edit: change the TEXT and run it;
## `--check` fails while this file is stale.
##
## Preloaded as TEXT. A constant with {name} in it is a function in TEXT:
## fill it with String.format, as in
## TEXT.BUSY_LINE.format({"work": phrase, "clock": clock}).

## editorHost.gamePanelIdle
const GAME_PANEL_IDLE := "Press Play (F5) to run the main scene."
## editorHost.gamePanelOwnWindow
const GAME_PANEL_OWN_WINDOW := "Your game is running in its own window"
## editorHost.play
const PLAY := "Play"
## editorHost.restart
const RESTART := "Reload"
## editorHost.stop
const STOP := "Stop"
## editorHost.starting
const STARTING := "Starting"
## editorHost.playShortcut
const PLAY_SHORTCUT := "F5"
## editorHost.stopShortcut
const STOP_SHORTCUT := "F8"
## editorHost.playTooltip
const PLAY_TOOLTIP := "Play"
## editorHost.restartTooltip
const RESTART_TOOLTIP := "Reload the game with your latest changes"
## editorHost.restartStaleTooltip
const RESTART_STALE_TOOLTIP := "The scene changed since this run started. Reload to see it"
## editorHost.stopTooltip
const STOP_TOOLTIP := "Stop the game"
## editorHost.startingTooltip
const STARTING_TOOLTIP := "The game is starting. It appears here as soon as it runs."
## editorHost.startingLine
const STARTING_LINE := "Starting the game"
## editorHost.startTimeout(seconds)
const START_TIMEOUT := "The game hasn't started after {seconds} s: the Flockbay app hasn't said it started or why it couldn't. Press Play (F5) to try again."
## editorHost.gameStale
const GAME_STALE := "The scene changed since this run started. Reload (F5) to see it."
## editorHost.playIsTheApps
const PLAY_IS_THE_APPS := "F5 runs the main scene in the Game screen."
## editorHost.askFlockbayMenu
const ASK_FLOCKBAY_MENU := "Ask Flockbay"
## editorHost.projectMenuExportInShip
const PROJECT_MENU_EXPORT_IN_SHIP := "Export in Publishing Tools…"
## editorHost.projectMenuExportInShipTooltip
const PROJECT_MENU_EXPORT_IN_SHIP_TOOLTIP := "Opens Export in this game's Publishing Tools. Godot's own Export… is below it."
## editorHost.runSceneUnsaved
const RUN_SCENE_UNSAVED := "Save this scene to run it on its own (F6). F5 runs the main scene."
## editorHost.mainSceneUnset
const MAIN_SCENE_UNSET := "No main scene has ever been defined. Select one?\nYou can change it later in \"Project Settings\" under the 'application' category."
## editorHost.mainSceneMissing(scene)
const MAIN_SCENE_MISSING := "Selected scene '{scene}' does not exist. Select a valid one?\nYou can change it later in \"Project Settings\" under the 'application' category."
## editorHost.mainSceneNotScene(scene)
const MAIN_SCENE_NOT_SCENE := "Selected scene '{scene}' is not a scene file. Select a valid one?\nYou can change it later in \"Project Settings\" under the 'application' category."
## editorHost.mainSceneSelect
const MAIN_SCENE_SELECT := "Select"
## editorHost.mainSceneSelectCurrent
const MAIN_SCENE_SELECT_CURRENT := "Select Current"
## editorHost.mainScenePickTitle
const MAIN_SCENE_PICK_TITLE := "Pick a Main Scene"
## editorHost.gameSuspend
const GAME_SUSPEND := "Suspend"
## editorHost.gameSuspendTooltip
const GAME_SUSPEND_TOOLTIP := "Force pause at SceneTree level. Stops all processing, but you can still interact with the project."
## editorHost.gameNextFrame
const GAME_NEXT_FRAME := "Next Frame"
## editorHost.gameInput
const GAME_INPUT := "Input"
## editorHost.gameInputTooltip
const GAME_INPUT_TOOLTIP := "Allow game input."
## editorHost.game2d
const GAME2D := "2D"
## editorHost.game2dTooltip
const GAME2D_TOOLTIP := "Disable game input and allow to select Node2Ds, Controls, and manipulate the 2D camera."
## editorHost.game3d
const GAME3D := "3D"
## editorHost.game3dTooltip
const GAME3D_TOOLTIP := "Disable game input and allow to select Node3Ds and manipulate the 3D camera."
## editorHost.gameCameraOverride
const GAME_CAMERA_OVERRIDE := "Override the in-game camera."
## editorHost.gameCameraOptions
const GAME_CAMERA_OPTIONS := "Camera Override Options"
## editorHost.gameResetCamera2d
const GAME_RESET_CAMERA2D := "Reset 2D Camera"
## editorHost.gameResetCamera3d
const GAME_RESET_CAMERA3D := "Reset 3D Camera"
## editorHost.gameEmbedOptions
const GAME_EMBED_OPTIONS := "Embedding Options"
## editorHost.gameEmbedOnNextPlay
const GAME_EMBED_ON_NEXT_PLAY := "Embed Game on Next Play"
## editorHost.nextStep(step)
const NEXT_STEP := "Next: {step}"
## editorHost.nextStepTooltip(step)
const NEXT_STEP_TOOLTIP := "Ask Flockbay for the next step: {step}\nThe game keeps running until the new build replaces it."
## editorHost.nextWorking
const NEXT_WORKING := "Flockbay is building your change. The game keeps running until the new build replaces it."
## editorHost.secondWindowTooltip
const SECOND_WINDOW_TOOLTIP := "Run a second instance of the game on this computer, as Player 2.\nIn a multiplayer game it joins this run. Press again to replace it."
## editorHost.captureTooltip
const CAPTURE_TOOLTIP := "Capture: freeze the game and mark what you mean.\nThe frame opens in the chat; ring a spot or click a node, then add it to your message."
## editorHost.inputMap
const INPUT_MAP := "Input Map"
## editorHost.inputMapTooltip
const INPUT_MAP_TOOLTIP := "This game's input actions and their bindings (Project Settings > Input Map)"
## editorHost.output
const OUTPUT := "Output"
## editorHost.outputTooltip
const OUTPUT_TOOLTIP := "What the game printed in its last run, and the errors it reported.\nClick a res:// path to open the script at that line."
## editorHost.outputEmpty
const OUTPUT_EMPTY := "Nothing printed yet. The game's print() output and its errors show here when it runs."
## editorHost.outputOneError
const OUTPUT_ONE_ERROR := "1 error"
## editorHost.outputErrors(count)
const OUTPUT_ERRORS := "{count} errors"
## editorHost.clearOutput
const CLEAR_OUTPUT := "Clear Output"
## editorHost.openInDebugger
const OPEN_IN_DEBUGGER := "Open in Debugger"
## editorHost.openInDebuggerTooltip
const OPEN_IN_DEBUGGER_TOOLTIP := "Show the Debugger: each error's stack trace and the variables at each frame."
## editorHost.noScriptEditor
const NO_SCRIPT_EDITOR := "Minimal has no Script editor. Choose a code editor in Settings › Developer › External editor, or switch to Standard."
## editorHost.diskChangedUnsaved(files)
const DISK_CHANGED_UNSAVED := "{files} changed on disk and has unsaved changes here. Reload from disk drops them; Ignore external changes saves them over the file."
## editorHost.linkDown
const LINK_DOWN := "Disconnected from Flockbay. Play waits until the editor reconnects; if it doesn't, restart the Flockbay app."
## editorHost.linkChip
const LINK_CHIP := "Disconnected from Flockbay"
## editorHost.linkChipTooltip
const LINK_CHIP_TOOLTIP := "The editor lost its connection to the Flockbay app, so Play and Flockbay's editor tools can't reach it.\nIt reconnects on its own; if this stays, restart the Flockbay app."
## editorHost.linkDownReason
const LINK_DOWN_REASON := "Disconnected from Flockbay. The editor reconnects on its own; if it doesn't, restart the Flockbay app."
## editorHost.viewBeginner
const VIEW_BEGINNER := "Minimal"
## editorHost.viewSimple
const VIEW_SIMPLE := "Standard"
## editorHost.viewFull
const VIEW_FULL := "Full"
## editorHost.viewSwitchTooltip
const VIEW_SWITCH_TOOLTIP := "Editor view"
## editorHost.viewBeginnerDetail
const VIEW_BEGINNER_DETAIL := "Minimal: the chat, the Game screen and Publishing Tools only."
## editorHost.viewSimpleDetail
const VIEW_SIMPLE_DETAIL := "Standard: Godot's editor without the Asset Store, Import and History docks."
## editorHost.viewFullDetail
const VIEW_FULL_DETAIL := "Full: Godot's whole editor. Play runs in the Game screen instead of Godot's run bar and Game view."
## editorHost.ship
const SHIP := "Publishing Tools"
## editorHost.commandFocusChat
const COMMAND_FOCUS_CHAT := "Focus Chat"
## editorHost.commandNewChat
const COMMAND_NEW_CHAT := "New Chat"
## editorHost.commandShowChats
const COMMAND_SHOW_CHATS := "Show Chats"
## editorHost.commandStopTurn
const COMMAND_STOP_TURN := "Stop Turn"
## editorHost.commandPickModel
const COMMAND_PICK_MODEL := "Switch Model"
## editorHost.commandSharePlaytest
const COMMAND_SHARE_PLAYTEST := "Share for Playtesting"
## editorHost.commandOpenShip
const COMMAND_OPEN_SHIP := "Open Publishing Tools"
## editorHost.commandOpenPlaytests
const COMMAND_OPEN_PLAYTESTS := "Open Playtests"
## editorHost.commandSwitchView
const COMMAND_SWITCH_VIEW := "Switch Editor View (Minimal/Standard/Full)"
## editorHost.commandOpenSettings
const COMMAND_OPEN_SETTINGS := "Open Settings"
## editorHost.commandOpenTerminal
const COMMAND_OPEN_TERMINAL := "Open in Terminal"
## editorHost.commandPalette
const COMMAND_PALETTE := "Command Palette"
## editorHost.busyLine(work, clock)
const BUSY_LINE := "Waiting for Godot · {work} · {clock}"
## editorHost.busyImporting(files)
const BUSY_IMPORTING := "importing {files}"
## editorHost.busyImportingKinds(files, kinds)
const BUSY_IMPORTING_KINDS := "importing {files} ({kinds})"
## editorHost.busyAssets
const BUSY_ASSETS := "assets"
## editorHost.busyOneFile(count)
const BUSY_ONE_FILE := "{count} file"
## editorHost.busyFiles(count)
const BUSY_FILES := "{count} files"
## editorHost.busyScanning
const BUSY_SCANNING := "scanning the project"
## editorHost.busyMounting
const BUSY_MOUNTING := "loading the scene"
## editorHost.busyReloading
const BUSY_RELOADING := "reloading scenes"
## editorHost.busySaving
const BUSY_SAVING := "saving scenes"
## editorHost.pageChat
const PAGE_CHAT := "the chat"
## editorHost.pageOpening(page)
const PAGE_OPENING := "Opening {page}…"
## editorHost.pageElapsed(seconds)
const PAGE_ELAPSED := "{seconds} s"
## editorHost.pageNotAnswering
const PAGE_NOT_ANSWERING := "Flockbay isn't answering the editor."
## editorHost.pageNotAnsweringDetail(page, seconds)
const PAGE_NOT_ANSWERING_DETAIL := "{page} comes from the Flockbay app, and the app hasn't answered in {seconds} s. Check that Flockbay is open, then try again."
## editorHost.pageUnreachable
const PAGE_UNREACHABLE := "Can't reach Flockbay."
## editorHost.pageUnreachableDetail(page)
const PAGE_UNREACHABLE_DETAIL := "Open this game from Flockbay to use {page}."
## editorHost.pageNoWebview2(page)
const PAGE_NO_WEBVIEW2 := "{page} couldn't start: this computer has no Microsoft Edge WebView2 Runtime."
## editorHost.pageNoWebview2Detail
const PAGE_NO_WEBVIEW2_DETAIL := "Flockbay's pages in the editor run in it. Install it, then try again."
## editorHost.pageWebview2Failed(page)
const PAGE_WEBVIEW2_FAILED := "{page} couldn't start: Microsoft Edge WebView2 failed to open it."
## editorHost.pageWebview2FailedDetail
const PAGE_WEBVIEW2_FAILED_DETAIL := "Try again. If it fails again, press Copy details and ask on Discord."
## editorHost.pageSlow(page)
const PAGE_SLOW := "{page} is taking longer than usual to open."
## editorHost.pageSlowDetail(seconds)
const PAGE_SLOW_DETAIL := "Microsoft Edge WebView2 hasn't answered in {seconds} s. Flockbay keeps trying in the background."
## editorHost.pageKeepsTrying
const PAGE_KEEPS_TRYING := "Flockbay keeps trying in the background."
## editorHost.chatMissingPart
const CHAT_MISSING_PART := "The chat couldn't start: Flockbay's editor plugin is missing its WebView extension. Reinstall Flockbay from flockbay.com."
## editorHost.pageMissingPart(page)
const PAGE_MISSING_PART := "{page} couldn't start: Flockbay's editor plugin is missing its WebView extension. Reinstall Flockbay from flockbay.com."
## editorHost.pageTryAgain
const PAGE_TRY_AGAIN := "Try again"
## editorHost.pageInstallWebview2
const PAGE_INSTALL_WEBVIEW2 := "Install WebView2"
## editorHost.pageGetHelp
const PAGE_GET_HELP := "Ask on Discord"
## editorHost.pageCopyDetails
const PAGE_COPY_DETAILS := "Copy details"
## editorHost.worldFileKept(file)
const WORLD_FILE_KEPT := "{file} is Flockbay's own and wasn't saved: Flockbay rebuilds it from the project's records. Make the change in the project's own scenes."
## editorHost.windowTitle(title)
const WINDOW_TITLE := "{title} - Flockbay"
## editorHost.windowTitleScene(scene, title)
const WINDOW_TITLE_SCENE := "{scene} - {title}"
## editorHost.windowTitleUnsaved(title)
const WINDOW_TITLE_UNSAVED := "(*) {title}"
## editorHost.windowTitleUnnamed
const WINDOW_TITLE_UNNAMED := "Unnamed Project"
## editorHost.historyFlockbay
const HISTORY_FLOCKBAY := "Flockbay: "
## editorHost.historyFlockbayNumbered(number)
const HISTORY_FLOCKBAY_NUMBERED := "Flockbay {number}: "
## editorHost.historySubagent(role)
const HISTORY_SUBAGENT := "Flockbay ({role}): "
## editorHost.historyMcp
const HISTORY_MCP := "Your agent (MCP): "
## editorHost.historyMcpNumbered(number)
const HISTORY_MCP_NUMBERED := "Your agent {number} (MCP): "
