@tool
extends RefCounted
## What the scene and node requests answer when a request cannot be done as
## asked: the router's failure value (`agent.gd`), so a helper deep inside a
## conversion returns it and every caller hands it on unchanged.

const FbAgent := preload("agent.gd")
const FbCompat := preload("../editor_compat.gd")


static func error(code: String, message: String) -> Dictionary:
	return FbAgent.failure(code, message)


static func is_error(value: Variant) -> bool:
	return value is Dictionary and (value as Dictionary).has(FbAgent.FAILURE_KEY)


static func error_body(value: Dictionary) -> Dictionary:
	return value[FbAgent.FAILURE_KEY]


## Where the request scanning the game's files is kept, on Engine.
const SCAN_TURN_META := "flockbay_agent_scan_turn"
## How long a scan nobody waits for waits for its turn, and then to land.
const SCAN_SOON_PATIENCE_MSEC := 120000


## One scan of the game's files at a time among an agent's requests.
##
## Requests reach the editor side by side, and several scan: each lets a scan
## already running land and then starts one of its own. `is_scanning()` turns
## false while the editor is still applying a scan and importing what it
## found, so two requests that both saw it false would start a scan inside
## another's. A request takes the turn before it scans and holds it until its
## scan has landed.
##
## Waits for the turn until `deadline_msec` (Time.get_ticks_msec) and answers
## the object that holds it, or null when the deadline came first. The caller
## keeps the object in a local and gives nothing back: when its function
## returns, or Godot cancels it for a script reload, the object is freed and
## the turn with it.
##
## The turn is not given while the editor imports: a scan asked for inside an
## import reimports inside it, which Godot refuses and then ends the editor on
## a fatal error.
static func scan_turn(tree: SceneTree, deadline_msec: int) -> RefCounted:
	var files := EditorInterface.get_resource_filesystem()
	while _scan_turn_held() or FbCompat.is_importing(files):
		if Time.get_ticks_msec() >= deadline_msec:
			return null
		await tree.process_frame
	var turn := RefCounted.new()
	Engine.set_meta(SCAN_TURN_META, weakref(turn))
	return turn


static func _scan_turn_held() -> bool:
	if not Engine.has_meta(SCAN_TURN_META):
		return false
	var holder: Variant = Engine.get_meta(SCAN_TURN_META)
	return holder is WeakRef and (holder as WeakRef).get_ref() != null


## Has the editor scan the game's files, for a change that does not wait for
## the scan: in its turn, which it holds until that scan has landed. Called
## without await.
static func scan_soon() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var deadline := Time.get_ticks_msec() + SCAN_SOON_PATIENCE_MSEC
	var turn: RefCounted = await scan_turn(tree, deadline)
	if turn == null:
		return
	var filesystem := EditorInterface.get_resource_filesystem()
	var landed := {"yes": false}
	var on_landed := func(_sources_exist: bool) -> void: landed["yes"] = true
	filesystem.sources_changed.connect(on_landed)
	filesystem.scan()
	while not landed["yes"] and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	filesystem.sources_changed.disconnect(on_landed)
