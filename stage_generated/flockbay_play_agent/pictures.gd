extends RefCounted

## Pictures of the running game, as the player sees it: the root viewport and
## the game's own interface. The Play shell's layer (its frame-rate overlay,
## toasts and "Click to play") is hidden for the frame a picture is drawn from, so a
## picture is the game's alone, and says when something of it was left out.
##
## A picture is the frame at the resolution the root viewport renders (its
## texture: the Game screen's size, or the size a Play's render_size fixed),
## every pixel, unless `max_size` asks for it smaller. With `region`
## ({x, y, width, height} in the frame's pixels) it is that part of the frame,
## clipped to the frame, at full resolution. It is JPEG unless `format` asks
## for PNG. It says its type, the frame's size, the Game screen's size, the
## part of the frame it is and the scale it was taken at, so a position in it
## maps back to the game's own coordinates. It waits for a frame drawn after
## the request, and draws one itself when none comes: a game whose Game screen
## is hidden, or a minimized one, draws nothing on its own.
##
## A picture whose base64 would not fit one reply on the app's line is not
## sent: the answer says how large it is and what does fit.
##
## With `when` (a condition, condition.gd: {node, property, op, value}, or
## {node, property, equals}), the picture is of the first frame on which it
## holds, such as the frame an alert icon turns visible or a health bar drops
## below 30. The rule is checked at the time handler's boundary, after the
## last node's _process and before the frame is drawn, on every frame; the
## frame it holds on is held there (the tree paused) until it is drawn, and
## let go right after the draw, so the game runs its next tick as if nothing
## had held it. A game that draws nothing on its own stays held until a frame
## is drawn here. A rule that never holds answers `not_seen`.
##
## Every picture names the moment of the game it is of (`at`, the time
## handler's stamp), and with `get` ([{node, properties?}]) carries those
## nodes' properties read on that same frame (`read`). Both are taken as the
## frame is drawn, on RenderingServer.frame_post_draw, after the frame's
## process step, its timers and tweens and before the next physics tick, so
## the values are the ones the picture shows. A frame drawn here because none
## came is read just before it is drawn; a frame a `when` holds is read as its
## hold lets go.
##
## With `node`, the picture is of that node, close, rather than of the frame:
## framed on its bounds (every GeometryInstance3D under it in 3D, the rect
## every CanvasItem under it draws in 2D) with `margin` of the picture left
## round them, from the game camera's own direction and projection unless
## `yaw` and `pitch` turn a 3D view. It is drawn by a camera of this handler's
## own, Camera3D or Camera2D, in a SubViewport that shares the World3D or
## World2D the node is drawn in and is drawn for this one picture, then freed.
## That camera is current only in its own SubViewport: the game's camera stays
## current, the game's viewport, its scripts and the Game screen are left as
## they are, and no node of the game is moved or changed. The game's interface
## and every CanvasLayer belong to the viewport the game draws in, not to the
## world, so they are not in a node picture. The view is aimed at the time
## handler's boundary, so it frames the node where the frame drawn with it
## shows it, and with `when` it is aimed on the frame the rule holds on. A
## VisibleOnScreenNotifier in the view counts as on screen for the frames the
## view is drawn on, as it would for any other camera in that world.
##
## A picture of the frame may hold the root viewport for itself. With
## `render_size` ([width, height]) the frame is drawn at that many pixels,
## whatever size the Game screen is: as a window that size shows the game where
## the game can size its window to it, else as a Play started with that
## render_size draws it (FrameHold says which, and what that changes);
## `render_size_2d` is the size held instead when no Camera3D is current in
## it, since a 2D game held larger can show more of its world rather than the
## same view sharper. With `render_scale` the 3D is drawn at that multiple of
## the frame's pixels and filtered down to it (bilinear 3D scaling, which uses
## that frame alone), so thin geometry and edges come out supersampled; the 2D
## canvas is drawn at the frame's own pixels either way. With `hide` (node
## paths) those nodes of the game are hidden for the picture. Each is put back
## as it was once the picture is taken, and the frames drawn between are the
## Game screen's for that moment. The answer's `held` says what was held.
##
## With `save_to` (an absolute file path) the picture is written to that file,
## every byte, and the answer carries its path and size in place of the
## picture, so no reply limit applies to it. With `preview` (a longest side in
## pixels) the answer also carries a JPEG of the same frame at most that size.

const TOPIC := "see"
const Codec := preload("codec.gd")
const Condition := preload("condition.gd")
## The most pixels on a side `max_size` may name.
const MOST_SIZE := 16384
## A picture stays in the chat's history and travels with every later model
## request, so it goes as JPEG unless PNG is asked for: a rendered frame is
## several times smaller than as PNG. PNG is lossless, for judging grain,
## banding, texture detail and edges with no JPEG artifacts in the way.
const FORMAT_JPEG := "jpeg"
const FORMAT_PNG := "png"
const JPEG_QUALITY := 0.85
## The most base64 one picture carries. Each hop of the app's line takes one
## reply of at most 16 MiB (this game's socket buffer, the bridge's WebSocket
## frame, the stage host frame and the coordinator's read of it), and a reply
## past any of them never arrives. The rest of the reply, its words and the
## nodes read on the frame, keeps the last MiB.
const PICTURE_MOST_BASE64 := 15 * 1024 * 1024
## How long a drawn frame is waited for before one is drawn here.
const FRESH_FRAME_WAIT_MSEC := 500
## How many drawn frames a picture is asked of before the answer is no.
const DRAWN_FRAME_TRIES := 4
## The grid of pixels a frame is read on to tell whether it is one colour, and
## how far apart two of its channels may be (of 1.0) and still be one colour.
const FLAT_SAMPLES := 24
const FLAT_TOLERANCE := 3.0 / 255.0
## The share of a node picture left empty on each side of the node's bounds
## when the request names none, and the most it may name.
const MARGIN_DEFAULT := 0.1
const MARGIN_MOST := 0.45
## The rendering settings a node picture's SubViewport takes from the viewport
## the node is drawn in, so the world is drawn there as the game draws it:
## antialiasing, debanding, occlusion culling, mesh LOD, the shadow atlas omni
## and spot lights draw into, texture filtering, and how 2D is filtered,
## snapped and culled. TAA and the game's 3D scaling stay at Godot's defaults:
## TAA and a temporal upscaler (FSR 2) build a frame from the frames before
## it, and the view is drawn fresh.
const VIEW_SETTINGS: Array[String] = [
	"msaa_2d", "msaa_3d", "screen_space_aa", "use_debanding", "use_occlusion_culling",
	"mesh_lod_threshold", "positional_shadow_atlas_size", "positional_shadow_atlas_16_bits",
	"positional_shadow_atlas_quad_0", "positional_shadow_atlas_quad_1",
	"positional_shadow_atlas_quad_2", "positional_shadow_atlas_quad_3",
	"anisotropic_filtering_level", "texture_mipmap_bias", "use_hdr_2d",
	"canvas_item_default_texture_filter", "canvas_item_default_texture_repeat",
	"snap_2d_transforms_to_pixel", "snap_2d_vertices_to_pixel", "canvas_cull_mask",
]
## SDFGI is built per view: a new view starts with none and converges over
## the frames the project's sdfgi/frames_to_converge names, an enum whose
## values are 5, 10, 15, 20, 25 and 30 frames in order.
const SDFGI_CONVERGE_SETTING := "rendering/global_illumination/sdfgi/frames_to_converge"
const SDFGI_FRAMES_PER_STEP := 5
## The 3D render scales a held frame may ask for: the frame's own pixels up to
## twice them on each side.
const RENDER_SCALE_LEAST := 1.0
const RENDER_SCALE_MOST := 2.0
## Frames drawn at a held size or 3D scale before the picture's: the first
## draw at a new size makes the render buffers anew and the interface lays
## itself out for it. TAA starts its history afresh with them and is drawn
## more; SDFGI, kept with the render buffers, converges as a node view's does.
const HOLD_SETTLE_FRAMES := 3
const HOLD_TAA_FRAMES := 16
## Frames a game in the editor's Game screen waits for the size the app gave
## its window to reach it: the app's resize is posted, and the window takes it
## on a frame of its own.
const WINDOW_ARRIVES_FRAMES := 60
## The most nodes `hide` may name.
const HIDE_MOST := 32
## The least and most a preview's longest side may be.
const PREVIEW_LEAST := 64
const PREVIEW_MOST := 1920

## The Engine.get_frames_drawn() count the latest frame drawn with a node
## picture brought, for the stats handler, which leaves that frame's Raster
## counts out: they add up every viewport a frame draws, the view's included.
## A frame's count goes up after its RenderingServer.frame_post_draw.
var view_drawn_frame := -1
var _agent: Node
## The frame held for a picture now, if one is: one at a time, so each puts
## back the settings it found.
var _hold: FrameHold = null


func _init(agent: Node) -> void:
	_agent = agent


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"screenshot":
			var max_size := 0
			if params.get("max_size") != null:
				max_size = clampi(int(params["max_size"]), 64, MOST_SIZE)
			var format := str(params.get("format", FORMAT_JPEG)).strip_edges().to_lower()
			if format != FORMAT_JPEG and format != FORMAT_PNG:
				return _agent.failure("bad_request", "Pass format as \"jpeg\" or \"png\". Nothing was pictured.")
			var region: Variant = null
			if params.get("region") != null:
				region = region_asked(params["region"])
				if region == null:
					return _agent.failure("bad_request", "Pass region as {\"x\": 800, \"y\": 400, \"width\": 640, \"height\": 360}: whole pixels of the frame, from its top left corner, width and height at least 1. Nothing was pictured.")
			var reads: Variant = params.get("get", [])
			if reads == null:
				reads = []
			if not (reads is Array):
				return _agent.failure("bad_request", "Pass get as a list, such as [{\"node\": \"HUD/Clock\", \"properties\": [\"text\"]}]. Nothing was pictured.")
			if not (reads as Array).is_empty() and _agent.handler("tree") == null:
				return _agent.failure("unknown_method", "This game has no tree handler staged, so it cannot read nodes with the picture. Press Play again.")
			var rule: Variant = params.get("when")
			if rule != null and not (rule is Dictionary):
				return _agent.failure("bad_request", "Pass when as an object: {\"node\": \"Guard/Alert\", \"property\": \"visible\", \"equals\": true} or {\"node\": \"HUD/Health\", \"property\": \"value\", \"op\": \"<\", \"value\": 30}.")
			var send: Variant = _send_asked(params, format)
			if send is Dictionary and (send as Dictionary).has(_agent.FAILURE_KEY):
				return send
			var hold: FrameHold = null
			if FrameHold.asked(params):
				if params.get("node") != null:
					return _agent.failure("bad_request", "render_size, render_size_2d, render_scale and hide hold the frame the game renders; a node picture is drawn in a view of its own, at max_size. Leave them out with node. Nothing was pictured.")
				if _hold != null:
					return _agent.failure("picture_busy", "Another picture is holding the frame at its own size, scale or hidden nodes. Ask again once it has answered. Nothing was pictured.")
				hold = FrameHold.new()
				var refused: Variant = hold.take(params, _agent)
				if refused != null:
					return refused
			var view: NodeView = null
			if params.get("node") != null:
				var made: Variant = _node_view(params, max_size)
				if made is Dictionary:
					return made
				view = made
			else:
				for framing in ["margin", "yaw", "pitch"]:
					if params.get(framing) != null:
						return _agent.failure("bad_request", "%s frames the picture of one node; pass node with it, or leave it out. Nothing was pictured." % framing)
			if hold != null and DisplayServer.get_name() != "headless":
				# The app sizes the window of a game in the editor's Game
				# screen: the size it is to be is the answer, and the picture
				# is asked for again once the window has it.
				var wanted := hold.window_wanted(_agent)
				if wanted != Vector2i.ZERO:
					return {"window_wanted": [wanted.x, wanted.y]}
				_hold = hold
				await hold.apply(self, _agent)
			var picture: Variant = _region_outside(region, view) if region != null else null
			if picture == null:
				if rule == null:
					picture = await screenshot(max_size, reads, format, region, view, send)
				else:
					picture = await screenshot_when(rule, max_size, reads, format, region, view, send)
			if view != null:
				view.release()
			if hold != null:
				hold.release()
				_hold = null
				if is_picture(picture):
					picture["held"] = hold.said()
			return picture
		"pick":
			return pick(params)
	return _agent.failure("unknown_method", "The running game has no picture called %s." % verb)


## The node under a point of the frame, for a creator who clicked it on a
## captured frame: `x` and `y` are fractions of the frame, 0 to 1 from its top
## left. In 3D, a ray from the current camera and its first collider; else the
## first 2D body or area under the point; else the deepest visible Control
## under it. `{path, name}`, the path from the running scene, or `{}` when
## nothing is there.
func pick(params: Dictionary) -> Variant:
	var fx: Variant = params.get("x")
	var fy: Variant = params.get("y")
	if not (fx is float or fx is int) or not (fy is float or fy is int):
		return _agent.failure("bad_request", "Pass x and y as fractions of the frame, from 0 to 1. Nothing was picked.")
	var viewport := _agent.get_viewport()
	var rect := viewport.get_visible_rect()
	var point := rect.position + Vector2(clampf(float(fx), 0.0, 1.0) * rect.size.x, clampf(float(fy), 0.0, 1.0) * rect.size.y)
	var found: Node = null
	var camera := viewport.get_camera_3d()
	if camera != null and camera.get_world_3d() != null:
		var from := camera.project_ray_origin(point)
		var query := PhysicsRayQueryParameters3D.create(from, from + camera.project_ray_normal(point) * camera.far)
		query.collide_with_areas = true
		var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			found = hit.get("collider") as Node
	if found == null and viewport.find_world_2d() != null:
		var query := PhysicsPointQueryParameters2D.new()
		query.position = viewport.get_canvas_transform().affine_inverse() * point
		query.collide_with_areas = true
		var hits := viewport.find_world_2d().direct_space_state.intersect_point(query, 1)
		if not hits.is_empty():
			found = (hits[0] as Dictionary).get("collider") as Node
	if found == null:
		found = _control_at(_agent.get_tree().root, point)
	if found == null:
		return {}
	var scene := _agent.get_tree().current_scene
	var path := str(found.get_path())
	if scene != null and (scene == found or scene.is_ancestor_of(found)):
		path = str(scene.get_path_to(found))
	return {"path": path, "name": str(found.name)}


## The deepest visible Control under `point` that takes the mouse, searched
## front to back; null when there is none.
func _control_at(node: Node, point: Vector2) -> Control:
	for index in range(node.get_child_count() - 1, -1, -1):
		var child := node.get_child(index)
		if child == _agent or (child is CanvasItem and not (child as CanvasItem).is_visible_in_tree()):
			continue
		var deeper := _control_at(child, point)
		if deeper != null:
			return deeper
		if child is Control:
			var control := child as Control
			if control.mouse_filter != Control.MOUSE_FILTER_IGNORE and control.get_global_rect().has_point(point):
				return control
	return null


## `{x, y, width, height}` of whole numbers, width and height at least 1, as
## a Rect2i in the frame's pixels; null for anything else.
static func region_asked(value: Variant) -> Variant:
	if not (value is Dictionary):
		return null
	var sides := []
	for key in ["x", "y", "width", "height"]:
		var side: Variant = (value as Dictionary).get(key)
		if not (side is int or side is float) or not is_equal_approx(float(side), roundf(float(side))):
			return null
		sides.append(roundi(float(side)))
	if sides[2] < 1 or sides[3] < 1:
		return null
	return Rect2i(sides[0], sides[1], sides[2], sides[3])


## How a picture in `format` is sent, as `params` asks: {save_to?, preview?};
## a failure that says why when either is not one this handler takes.
func _send_asked(params: Dictionary, format: String) -> Variant:
	var send := {}
	if params.get("save_to") != null:
		var path := str(params["save_to"]).strip_edges()
		var extension := path.get_extension().to_lower()
		var fits: bool = (extension == "png") if format == FORMAT_PNG else (extension == "jpg" or extension == "jpeg")
		if path.is_empty() or path.contains("://") or not path.is_absolute_path() or not fits:
			return _agent.failure("bad_request", "Pass save_to as an absolute file path ending in .%s for a %s picture. Nothing was pictured." % ["png" if format == FORMAT_PNG else "jpg", format.to_upper()])
		if not DirAccess.dir_exists_absolute(path.get_base_dir()):
			return _agent.failure("picture_not_saved", "The folder %s is not there, so a picture cannot be written into it. Nothing was pictured." % path.get_base_dir())
		send["save_to"] = path
	if params.get("preview") != null:
		var side: Variant = params["preview"]
		if not (side is int or side is float) or roundi(float(side)) < PREVIEW_LEAST or roundi(float(side)) > PREVIEW_MOST:
			return _agent.failure("bad_value", "preview is the longest side of a JPEG of the same frame, from %d to %d pixels, such as 1280. Nothing was pictured." % [PREVIEW_LEAST, PREVIEW_MOST])
		send["preview"] = roundi(float(side))
	return send


## Whether an answer is a picture: sent in it, or written to the file it names.
static func is_picture(answer: Variant) -> bool:
	return answer is Dictionary and ((answer as Dictionary).has("image") or (answer as Dictionary).has("saved"))


## One frame drawn after now, or drawn here when none comes, for a held frame
## to settle on.
func drawn_frame() -> void:
	await _await_fresh_frame(Moment.new(null, null, []))


## The answer for a region that has no pixel in the picture asked for: the
## frame the root viewport renders now, or the node picture `view` draws.
## Null when it has some, or the frame's size is not known yet.
func _region_outside(region: Rect2i, view: NodeView) -> Variant:
	var size := Vector2i.ZERO
	if view != null:
		size = view.size
	else:
		size = FrameHold.frame_size(_agent.get_viewport())
	var frame := Rect2i(Vector2i.ZERO, size)
	if frame.size.x < 1 or frame.size.y < 1 or frame.intersects(region):
		return null
	var what := "frame the game renders" if view == null else "picture of %s" % view.path
	return _agent.failure("region_outside_frame", "The region %s has no pixel in the %dx%d %s. Nothing was pictured. Give x, y, width and height in its pixels, (0, 0) at its top left corner." % [
		_rect_words(region), frame.size.x, frame.size.y, what])


## `{image, mime, width, height, source_width, source_height, screen_width,
## screen_height, scale, region?, region_asked?, at, read?}`: a base64 JPEG or
## PNG and the numbers that map it back to the game, the moment of the game it
## is of, and `reads` read on that frame. `max_size` 0 keeps every pixel. With
## `view`, the picture is that node picture, and `node` says how it maps to
## the game's world in place of the Game screen's size.
func screenshot(max_size: int, reads: Array = [], format := FORMAT_JPEG, region: Variant = null, view: NodeView = null, send := {}) -> Variant:
	var out := _shell_out() if view == null else [null, false]
	var picture: Variant = await _screenshot_now(max_size, reads, format, region, view, send)
	_shell_back(out, picture)
	return picture


func _screenshot_now(max_size: int, reads: Array, format: String, region: Variant, view: NodeView, send: Dictionary) -> Variant:
	if DisplayServer.get_name() == "headless":
		return _agent.failure("no_window", "The game is running without a window, so it draws nothing to take a picture of.")
	var moment := Moment.new(_agent.handler("time"), _agent.handler("tree"), reads)
	# A game that has only just started, or whose window was hidden a moment
	# ago, can hand back an empty texture for the frame it just drew. It is
	# asked again, a frame drawn here each time, before the answer is no.
	for attempt in DRAWN_FRAME_TRIES:
		if view == null:
			await _await_fresh_frame(moment)
		else:
			await _await_view_frame(view, moment)
			if view.gone():
				return _agent.failure("not_found", view.gone_words())
		var image := _drawn_image(view)
		if image != null and not image.is_empty():
			return _framed(moment, _encoded(image, max_size, format, region, view, send))
	var size: Vector2 = _agent.get_viewport().get_visible_rect().size
	if size.x < 1.0 or size.y < 1.0 or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED:
		return _agent.failure("picture_empty", "The game's window is minimized or has no size, so it draws nothing to take a picture of. Read what the game is doing with flockbay_game_get or flockbay_game_tree, or ask the creator to bring the Game screen up.")
	return _agent.failure("picture_empty", "The game drew no picture in %d frames. Read what it is doing with flockbay_game_get or flockbay_game_tree, and ask for a picture again once it has shown something." % DRAWN_FRAME_TRIES)


## The picture of the first frame on which `rule` holds: the picture's fields
## and `when`, {path, property, value, tick, after_ms, already, paused}, with
## `found_as` when the path was read as another node. `already` says the rule
## held when it was asked, so the frame is that one and not a change caught.
## With `pause`, the game stays paused on that frame, as the agent's pause,
## and a picture of it that could not be sent says so. `reads` are read on
## that frame, and a node picture `view` is aimed on it.
func screenshot_when(rule: Dictionary, max_size: int, reads: Array = [], format := FORMAT_JPEG, region: Variant = null, view: NodeView = null, send := {}) -> Variant:
	if DisplayServer.get_name() == "headless":
		return _agent.failure("no_window", "The game is running without a window, so it draws nothing to take a picture of.")
	var time: Object = _agent.handler("time")
	var reader: Object = _agent.handler("tree")
	if time == null or reader == null:
		return _agent.failure("unknown_method", "This game has no time or tree handler staged, so it cannot wait for a frame. Press Play again.")
	var watch := Condition.new(reader, _agent.get_tree(), time)
	var problem := watch.take(rule, "when")
	if not problem.is_empty():
		watch.release()
		var parts := problem.split(": ", true, 1)
		return _agent.failure(parts[0], "%s Nothing was pictured." % (parts[1] if parts.size() > 1 else problem))
	var wait_ms := watch.wait_ms
	var now: Variant = watch.check()
	var already: bool = now is bool and now
	var started := Time.get_ticks_msec()
	while true:
		await time.boundary
		var holds: Variant = watch.check()
		if Codec.is_error(holds):
			watch.release()
			var body: Dictionary = Codec.error_body(holds)
			return _agent.failure(str(body["code"]), "%s Nothing was pictured." % body["message"])
		if holds:
			break
		if Time.get_ticks_msec() - started >= wait_ms:
			watch.release()
			return _agent.failure("not_seen", "%s Nothing was pictured. Wait longer with timeout_seconds, or set the moment up first (flockbay_game_set, flockbay_game_input)." % watch.not_met_words(wait_ms))
	# At the boundary of the frame the rule holds on: held there until drawn.
	var caught := watch.held(Time.get_ticks_msec() - started, already)
	watch.release()
	caught["tick"] = time.tick()
	caught["paused"] = bool(rule.get("pause", false))
	time.freeze_frame()
	if caught["paused"]:
		time.hold_from_here()
	var picture: Variant = await _picture_of_held_frame(time, max_size, reads, format, region, view, send)
	if is_picture(picture):
		picture["when"] = caught
		if reader.node_named(watch.asked) != watch.node:
			picture["found_as"] = {"asked": watch.asked, "path": watch.path}
	elif caught["paused"] and picture is Dictionary and (picture as Dictionary).has(_agent.FAILURE_KEY):
		var body: Dictionary = picture[_agent.FAILURE_KEY]
		body["message"] = "%s The game is paused on the frame the rule held on (game tick %d): picture it again without when." % [body["message"], caught["tick"]]
	return picture


## The picture of the frame the game is held on, from the boundary it was
## held at. The frame drawn next is that one; the hold lets go right after it
## is drawn, once its moment and `reads` are taken. A game that draws nothing
## on its own has it drawn here, held. A node picture `view` is aimed on the
## held frame and drawn with it; the hold lets go once the view is drawn.
func _picture_of_held_frame(time: Object, max_size: int, reads: Array, format: String, region: Variant, view: NodeView = null, send := {}) -> Variant:
	var out := _shell_out() if view == null else [null, false]
	var picture: Variant = await _held_frame_now(time, max_size, reads, format, region, view, send)
	_shell_back(out, picture)
	return picture


func _held_frame_now(time: Object, max_size: int, reads: Array, format: String, region: Variant, view: NodeView, send: Dictionary) -> Variant:
	var moment := Moment.new(time, _agent.handler("tree"), reads)
	if view != null:
		await _await_view_frame(view, moment, Callable(time, "thaw_frame"))
		if view.gone():
			return _agent.failure("not_found", view.gone_words())
		var drawn_view := _drawn_image(view)
		if drawn_view != null and not drawn_view.is_empty():
			return _framed(moment, _encoded(drawn_view, max_size, format, region, view, send))
		return _agent.failure("picture_empty", "The game drew that frame but handed back an empty picture of %s on it. Pause on it with pause: true and take flockbay_game_screenshot with node." % view.path)
	var drawn := {"yes": false}
	var let_go := func() -> void:
		drawn["yes"] = true
		moment.take()
		time.thaw_frame()
	RenderingServer.frame_post_draw.connect(let_go, CONNECT_ONE_SHOT)
	await _agent.get_tree().process_frame
	if drawn["yes"]:
		# Nothing is drawn between that frame and the next process step, so the
		# viewport still holds it.
		var texture := _agent.get_viewport().get_texture()
		var image := texture.get_image() if texture != null else null
		if image != null and not image.is_empty():
			return _framed(moment, encode(image, max_size, format, region, send))
		return _agent.failure("picture_empty", "The game drew that frame but handed back an empty picture of it. Pause on it with pause: true and take flockbay_game_screenshot.")
	RenderingServer.frame_post_draw.disconnect(let_go)
	var picture: Variant = await screenshot(max_size, reads, format, region, null, send)
	time.thaw_frame()
	return picture


## Takes the Play shell off the screen for the frame about to be drawn, so an
## agent's picture of the game is the game's alone: its frame-rate overlay,
## its card and a toast are left out. Answers [shell, whether any of it was
## showing], or [null, false] in a game without it. The shell comes back in
## _shell_back, after the frame is taken.
func _shell_out() -> Array:
	var time: Object = _agent.handler("time")
	var shell: Node = time.shell() if time != null else null
	if shell == null or not shell.has_method("hide_for_picture"):
		return [null, false]
	return [shell, bool(shell.hide_for_picture())]


## Puts the shell back, and says on the picture when something of it was
## left out of it (`flockbay_layer_left_out`).
func _shell_back(out: Array, picture: Variant) -> void:
	if out[0] != null and is_instance_valid(out[0]):
		out[0].show_after_picture()
	if out[1] and is_picture(picture):
		picture["flockbay_layer_left_out"] = true


## An encoded picture with the moment it is of and what was read on it; an
## answer that is not a picture as it is.
static func _framed(moment: Moment, picture: Dictionary) -> Dictionary:
	return moment.onto(picture) if is_picture(picture) else picture


## What the last draw left in the root viewport, or in the node picture
## `view`; null when there is no texture to read.
func _drawn_image(view: NodeView) -> Image:
	var texture: Texture2D = view.viewport.get_texture() if view != null else _agent.get_viewport().get_texture()
	return texture.get_image() if texture != null else null


## `image` encoded as `encode` does. A node picture is drawn at the size it
## was asked for, so every pixel of it is sent, and it says how it maps to the
## game's world.
func _encoded(image: Image, max_size: int, format: String, region: Variant, view: NodeView, send: Dictionary) -> Dictionary:
	if view == null:
		var framed := encode(image, max_size, format, region, send)
		# A whole frame of one colour is a game that draws nothing: the
		# answer says so, so nobody has to read it off the picture.
		if region == null and is_picture(framed):
			var flat := flat_colour(image)
			if not flat.is_empty():
				framed["flat"] = flat
		return framed
	var picture := encode(image, 0, format, region, send)
	if is_picture(picture):
		view.describe(picture)
	return picture


## The colour every pixel of `image` has, as "#rrggbb", or "" when it has
## more than one: a grid of FLAT_SAMPLES x FLAT_SAMPLES pixels across it, each
## within FLAT_TOLERANCE of the first in every channel. One colour is what a
## game with no current camera, or an empty scene, leaves on the screen: the
## clear colour.
static func flat_colour(image: Image) -> String:
	var width := image.get_width()
	var height := image.get_height()
	if width < 1 or height < 1:
		return ""
	var first := image.get_pixel(0, 0)
	for row in FLAT_SAMPLES:
		var y := mini(height - 1, int(float(row) * float(height - 1) / float(FLAT_SAMPLES - 1)))
		for column in FLAT_SAMPLES:
			var x := mini(width - 1, int(float(column) * float(width - 1) / float(FLAT_SAMPLES - 1)))
			var pixel := image.get_pixel(x, y)
			if absf(pixel.r - first.r) > FLAT_TOLERANCE or absf(pixel.g - first.g) > FLAT_TOLERANCE or absf(pixel.b - first.b) > FLAT_TOLERANCE:
				return ""
	return "#" + first.to_html(false)


## `image`, the frame, as a base64 picture in `format`: the part `region`
## names (clipped to the frame) or all of it, every pixel unless `max_size`
## (above 0) is smaller than its longest side, with its type, the frame's and
## the Game screen's sizes, the part of the frame it is and the scale it was
## taken at. A picture whose base64 is past what one reply on the app's line
## carries is a failure that says what fits instead. `send` may have it
## written to a file (`save_to`) in place of sent, and a JPEG preview of it
## sent beside it (`preview`, its longest side).
func encode(image: Image, max_size: int, format := FORMAT_JPEG, region: Variant = null, send := {}) -> Dictionary:
	var frame := Rect2i(0, 0, image.get_width(), image.get_height())
	var area := frame
	if region != null:
		area = frame.intersection(region)
		if area.size.x < 1 or area.size.y < 1:
			return _agent.failure("region_outside_frame", "The region %s has no pixel in the %dx%d frame the game renders. Nothing was pictured. Give x, y, width and height in the frame's pixels, (0, 0) at its top left corner." % [
				_rect_words(region), frame.size.x, frame.size.y])
		if area != frame:
			image = image.get_region(area)
	var width := image.get_width()
	var height := image.get_height()
	var scale := 1.0
	var longest := maxi(width, height)
	if max_size > 0 and longest > max_size:
		scale = float(max_size) / float(longest)
		image.resize(maxi(1, roundi(width * scale)), maxi(1, roundi(height * scale)), Image.INTERPOLATE_LANCZOS)
	if image.get_format() != Image.FORMAT_RGB8:
		image.convert(Image.FORMAT_RGB8)
	var png := format == FORMAT_PNG
	var bytes := image.save_png_to_buffer() if png else image.save_jpg_to_buffer(JPEG_QUALITY)
	var what := "%dx%d %s" % [image.get_width(), image.get_height(), "PNG" if png else "JPEG"]
	if bytes.is_empty():
		return _agent.failure("picture_empty", "Godot could not encode the frame as a %s. Ask again, or with the other format." % what)
	var preview := _preview_of(image, int(send.get("preview", 0)))
	var save_to := str(send.get("save_to", ""))
	var base64_size: int = (bytes.size() + 2) / 3 * 4 if save_to.is_empty() else 0
	var preview_size := str(preview.get("image", "")).length()
	if base64_size + preview_size > PICTURE_MOST_BASE64:
		var subject := "the %dx%d frame" % [frame.size.x, frame.size.y] if area == frame else "the region %s of the %dx%d frame" % [_rect_words(area), frame.size.x, frame.size.y]
		var with_preview := " with its preview" if preview_size > 0 else ""
		return _agent.failure("picture_too_large", "A %s of %s%s is %.1f MB as base64, past the %d MB one reply from the game carries, so it was not sent. Ask for a smaller region of it (full resolution), format \"jpeg\", or a max_size." % [
			what, subject, with_preview, (base64_size + preview_size) / 1048576.0, PICTURE_MOST_BASE64 / 1048576])
	var screen: Vector2i = _agent.get_tree().root.size
	if _hold != null and _hold.game_screen() != Vector2i.ZERO:
		screen = _hold.game_screen()
	var picture := {
		"mime": "image/png" if png else "image/jpeg",
		"width": image.get_width(),
		"height": image.get_height(),
		"source_width": frame.size.x,
		"source_height": frame.size.y,
		"screen_width": screen.x,
		"screen_height": screen.y,
		"scale": scale,
	}
	if save_to.is_empty():
		picture["image"] = Marshalls.raw_to_base64(bytes)
	else:
		var unsaved := _write(save_to, bytes)
		if not unsaved.is_empty():
			return _agent.failure("picture_not_saved", "The %s could not be written to %s (%s). Nothing was kept." % [what, save_to, unsaved])
		picture["saved"] = save_to
		picture["bytes"] = bytes.size()
	if not preview.is_empty():
		picture["preview"] = preview
	if region != null:
		picture["region"] = _rect_json(area)
		if area != region:
			picture["region_asked"] = _rect_json(region)
	return picture


## A JPEG of `image` at most `side` pixels on its longest side, as
## {image, mime, width, height}; empty when `side` is 0.
static func _preview_of(image: Image, side: int) -> Dictionary:
	if side <= 0:
		return {}
	var small := image.duplicate() as Image
	var longest := maxi(small.get_width(), small.get_height())
	if longest > side:
		var scale := float(side) / float(longest)
		small.resize(maxi(1, roundi(small.get_width() * scale)), maxi(1, roundi(small.get_height() * scale)), Image.INTERPOLATE_LANCZOS)
	var bytes := small.save_jpg_to_buffer(JPEG_QUALITY)
	if bytes.is_empty():
		return {}
	return {"image": Marshalls.raw_to_base64(bytes), "mime": "image/jpeg", "width": small.get_width(), "height": small.get_height()}


## Writes `bytes` to the file at `path`, in place of what is there: empty when
## it is written, else why not, and no part of it is left there.
static func _write(path: String, bytes: PackedByteArray) -> String:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return error_string(FileAccess.get_open_error())
	file.store_buffer(bytes)
	var error := file.get_error()
	file.close()
	if error == OK:
		return ""
	DirAccess.remove_absolute(path)
	return error_string(error)


static func _rect_json(rect: Rect2i) -> Dictionary:
	return {"x": rect.position.x, "y": rect.position.y, "width": rect.size.x, "height": rect.size.y}


static func _rect_words(rect: Rect2i) -> String:
	return "%dx%d at (%d, %d)" % [rect.size.x, rect.size.y, rect.position.x, rect.position.y]


## Waits for a frame drawn after now, or draws one, and has `moment` taken on
## that frame: as it is drawn, or just before the frame drawn here.
func _await_fresh_frame(moment: Moment) -> void:
	var state := {"drawn": false}
	var mark := func() -> void:
		state["drawn"] = true
		moment.take()
	RenderingServer.frame_post_draw.connect(mark, CONNECT_ONE_SHOT)
	var deadline := Time.get_ticks_msec() + FRESH_FRAME_WAIT_MSEC
	var tree := _agent.get_tree()
	while not state["drawn"] and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	if not state["drawn"]:
		RenderingServer.frame_post_draw.disconnect(mark)
		moment.take()
		RenderingServer.force_draw(false)


## Draws the node picture `view`, has `moment` taken on the frame it is drawn
## on, then calls `drawn` (where a held frame lets go). Until it is drawn the
## view is aimed again at every time handler boundary, after the last node's
## _process and before the frame is drawn, so it frames the node where the
## frame drawn with it shows it. A view whose world builds its lighting up
## over frames is drawn that many frames, and the last is kept. A game that
## draws nothing on its own has what is left drawn here.
func _await_view_frame(view: NodeView, moment: Moment, drawn := Callable()) -> void:
	var time: Object = _agent.handler("time")
	var each_frame: Signal = time.boundary if time != null else _agent.get_tree().process_frame
	var frames: int = view.settle_frames
	var state := {"count": 0}
	var count := func() -> void:
		view_drawn_frame = Engine.get_frames_drawn() + 1
		state["count"] += 1
		if state["count"] == frames:
			moment.take()
			if drawn.is_valid():
				drawn.call()
	view.aim()
	view.draw(frames)
	RenderingServer.frame_post_draw.connect(count)
	var deadline := Time.get_ticks_msec() + FRESH_FRAME_WAIT_MSEC
	while state["count"] < frames and Time.get_ticks_msec() < deadline:
		await each_frame
		if state["count"] < frames:
			view.aim()
	RenderingServer.frame_post_draw.disconnect(count)
	while state["count"] < frames:
		view.aim()
		state["count"] += 1
		var last: bool = state["count"] == frames
		if last:
			moment.take()
		RenderingServer.force_draw(false)
		if last and drawn.is_valid():
			drawn.call()
	view.stop()


## The node picture `params` asks for, its SubViewport and camera made and
## aimed but not drawn; a failure that says why when the node, or the framing
## asked for, cannot be pictured.
func _node_view(params: Dictionary, max_size: int) -> Variant:
	var reader: Object = _agent.handler("tree")
	if reader == null:
		return _agent.failure("unknown_method", "This game has no tree handler staged, so it cannot find a node to picture. Press Play again.")
	var asked := str(params["node"]).strip_edges()
	var found: Variant = reader.resolve_node(asked)
	if Codec.is_error(found):
		var body: Dictionary = Codec.error_body(found)
		return _agent.failure(str(body["code"]), "%s Nothing was pictured." % body["message"])
	var margin := MARGIN_DEFAULT
	if params.get("margin") != null:
		var given: Variant = params["margin"]
		if not (given is float or given is int) or float(given) < 0.0 or float(given) > MARGIN_MOST:
			return _agent.failure("bad_value", "margin is the share of the picture left empty on each side of the node, from 0 to %s, such as 0.1. Nothing was pictured." % MARGIN_MOST)
		margin = float(given)
	var angles := {}
	for angle in ["yaw", "pitch"]:
		if params.get(angle) != null:
			var given: Variant = params[angle]
			if not (given is float or given is int):
				return _agent.failure("bad_request", "Pass %s in degrees, such as 45. Nothing was pictured." % angle)
			angles[angle] = float(given)
	if absf(float(angles.get("pitch", 0.0))) > 90.0:
		return _agent.failure("bad_value", "pitch is %s; it runs from -90 (looking straight down) to 90 (straight up). Nothing was pictured." % angles["pitch"])
	var view := NodeView.new(found, margin, angles)
	if reader.node_named(asked) != found:
		view.found_as = {"asked": asked, "path": str((found as Node).get_path())}
	var why: Variant = view.make(_agent, max_size)
	if why != null:
		view.release()
		return _agent.failure(str(why[0]), "%s Nothing was pictured." % why[1])
	return view


## One node picture: the node, a camera of this handler's own that frames it,
## and the SubViewport that camera draws in, which shares the World3D or
## World2D the node is drawn in. The camera is current only in that
## SubViewport. Made for one picture and freed after it.
class NodeView:
	extends RefCounted

	var subject: Node
	var margin := MARGIN_DEFAULT
	## The yaw and pitch asked for, in degrees; the rest are the game camera's.
	var angles := {}
	## {asked, path} when the path asked for named the node only by search.
	var found_as := {}
	## The node's path from the root, as it was when the view was made.
	var path := ""
	## "3d" or "2d": the world the node is drawn in, and so the camera.
	var kind := ""
	## The pixels the view is drawn at.
	var size := Vector2i.ZERO
	## How many frames the view is drawn before the last one is kept.
	var settle_frames := 1
	var viewport: SubViewport = null
	var camera: Node = null
	## The game camera's auto exposure, which adapts over time and starts
	## afresh in a new view.
	var auto_exposure := false
	## Arguments asked for that this kind of view does not use.
	var ignored := PackedStringArray()
	## What the latest aim framed: the bounds and the camera, for the reply.
	var framed := {}
	var _game_camera_path := ""
	## Camera3D's own field of view, for a game with no Camera3D of its own.
	var _default_fov := 0.0
	## Why the node cannot be framed, when no aim has framed it.
	var _cannot := ""
	var _gone := false

	func _init(node: Node, margin_asked: float, angles_asked: Dictionary) -> void:
		subject = node
		margin = margin_asked
		angles = angles_asked
		path = str(node.get_path())

	## Makes the SubViewport and its camera under `agent` and aims it once:
	## null when it can be drawn, else [code, words] saying why it cannot.
	func make(agent: Node, max_size: int) -> Variant:
		var game_view := subject.get_viewport()
		kind = _kind_of(subject, game_view.find_world_2d().canvas)
		if kind.is_empty():
			return ["nothing_to_frame", "%s (%s) is neither a 3D node nor drawn in the 2D world, and nothing under it is, so there is nothing to frame. Name a node that is or holds a mesh, sprite or other drawn node; flockbay_game_tree lists what is under it." % [path, subject.get_class()]]
		if kind == "interface":
			var layer: Node = Codec.canvas_layer_node(subject as CanvasItem)
			var on := ("the CanvasLayer %s" % layer.get_path()) if layer != null else "a canvas of its own"
			return ["drawn_on_interface", "%s is drawn on %s, over the world: it belongs to the viewport the game draws in, which a node picture does not draw. flockbay_game_screenshot without node pictures it as the player sees it, and a region of that picture looks closely." % [path, on]]
		size = _size_of(game_view, max_size)
		if size.x < 1 or size.y < 1:
			return ["picture_empty", "The viewport %s is drawn in has no size yet, so there is no frame to draw it at." % path]
		var game: Camera3D = game_view.get_camera_3d() if kind == "3d" else null
		if kind == "3d" and game == null and angles.size() < 2:
			return ["no_game_camera", "No Camera3D is current in the viewport %s is drawn in, so there is no game camera to look along. Pass yaw and pitch in degrees, as a Camera3D's rotation_degrees.y and .x." % path]
		if kind == "2d":
			for angle in angles:
				ignored.append(angle)
		viewport = SubViewport.new()
		viewport.name = "FlockbayNodePicture"
		viewport.size = size
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		viewport.gui_disable_input = true
		for setting in VIEW_SETTINGS:
			viewport.set(setting, game_view.get(setting))
		if kind == "3d":
			var world := game_view.find_world_3d()
			viewport.world_3d = world
			var view := Camera3D.new()
			_default_fov = view.fov
			var environment: Environment = game.environment if game != null and game.environment != null else world.environment
			if environment == null:
				environment = world.fallback_environment
			if environment != null and environment.sdfgi_enabled:
				settle_frames = (int(ProjectSettings.get_setting(SDFGI_CONVERGE_SETTING)) + 1) * SDFGI_FRAMES_PER_STEP
			var attributes: CameraAttributes = game.attributes if game != null and game.attributes != null else world.camera_attributes
			auto_exposure = attributes != null and attributes.auto_exposure_enabled
			if game != null and game.attributes != null:
				var copied := game.attributes.duplicate() as CameraAttributes
				var practical := copied as CameraAttributesPractical
				if practical != null:
					# Depth of field focuses at the game camera's own distance; the
					# view stands elsewhere, so that blur would fall on the node.
					practical.dof_blur_far_enabled = false
					practical.dof_blur_near_enabled = false
				view.attributes = copied
			camera = view
		else:
			viewport.world_2d = game_view.find_world_2d()
			viewport.disable_3d = true
			camera = Camera2D.new()
		# Off (Node.PHYSICS_INTERPOLATION_MODE_OFF), where Godot has it (4.3).
		if "physics_interpolation_mode" in camera:
			camera.set(&"physics_interpolation_mode", 2)
		viewport.add_child(camera)
		agent.add_child(viewport)
		camera.call("make_current")
		aim()
		if framed.is_empty():
			return ["nothing_to_frame", _cannot if not _cannot.is_empty() else "%s has nothing drawn under it to frame." % path]
		return null

	## Points the camera at the node as it is now. A node that has left the
	## game is noted, and the view keeps its last aim.
	func aim() -> void:
		if not is_instance_valid(subject) or not subject.is_inside_tree():
			_gone = true
			return
		if kind == "3d":
			_aim_3d()
		else:
			_aim_2d()

	func gone() -> bool:
		return _gone

	func gone_words() -> String:
		return "%s left the game before it was pictured. Nothing was pictured." % path

	## Has the view drawn on the next frame, or on every frame from the next
	## while it settles.
	func draw(frames: int) -> void:
		if viewport != null:
			viewport.render_target_update_mode = SubViewport.UPDATE_ONCE if frames <= 1 else SubViewport.UPDATE_ALWAYS

	func stop() -> void:
		if viewport != null:
			viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED

	## Frees the SubViewport and its camera.
	func release() -> void:
		if viewport != null and is_instance_valid(viewport):
			viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
			viewport.queue_free()
		viewport = null
		camera = null

	## Says on the picture what it is of, the node's bounds and the camera that
	## drew it, in place of the Game screen's size, which it is not drawn at.
	func describe(picture: Dictionary) -> void:
		picture.erase("screen_width")
		picture.erase("screen_height")
		var node := {"path": path, "kind": kind, "margin": margin, "game_camera": _game_camera_path}
		node.merge(framed)
		if not found_as.is_empty():
			node["found_as"] = found_as
		if settle_frames > 1:
			node["settled_frames"] = settle_frames
		if auto_exposure:
			node["auto_exposure"] = true
		if not ignored.is_empty():
			node["ignored"] = Array(ignored)
		picture["node"] = node

	## Frames the bounds of the geometry under the node from the game camera's
	## direction, or yaw and pitch, with the game camera's projection kind: an
	## orthographic view sized to the bounds, or a perspective view at the game
	## camera's vertical FOV moved back until they fit. With no geometry under
	## it, the view is centred on the node at the game camera's own scale.
	func _aim_3d() -> void:
		var view := camera as Camera3D
		var game: Camera3D = subject.get_viewport().get_camera_3d()
		var measured := _geometry(game.cull_mask if game != null else view.cull_mask)
		var count: int = measured["count"]
		if count == 0 and not (subject is Node3D):
			_cannot = "Nothing under %s draws geometry any more, so there is nothing to frame." % path
			return
		if game == null and (count == 0 or angles.size() < 2):
			_cannot = "%s draws no geometry and the game has no current Camera3D, so nothing gives the picture a scale. Name a node that holds a mesh." % path
			return
		var box: AABB = measured["box"]
		var center: Vector3 = box.get_center() if count > 0 else (subject as Node3D).global_position
		var basis := _basis(game)
		var right := basis.x
		var up := basis.y
		var forward := -basis.z
		# Every corner of the bounds on the view's axes, from their centre.
		var along: Array[Vector3] = []
		var low := Vector3(INF, INF, INF)
		var high := Vector3(-INF, -INF, -INF)
		for index in (8 if count > 0 else 1):
			var offset: Vector3 = (box.get_endpoint(index) - center) if count > 0 else Vector3.ZERO
			var axes := Vector3(offset.dot(right), offset.dot(up), offset.dot(forward))
			along.append(axes)
			low = Vector3(minf(low.x, axes.x), minf(low.y, axes.y), minf(low.z, axes.z))
			high = Vector3(maxf(high.x, axes.x), maxf(high.y, axes.y), maxf(high.z, axes.z))
		var aspect := float(size.x) / float(size.y)
		var fill := 1.0 - 2.0 * margin
		var orthographic := game != null and game.projection == Camera3D.PROJECTION_ORTHOGONAL
		# The projection the game camera draws with, so a view keeps its FOV
		# whatever sets it: fov and keep_aspect, or physical attributes.
		var game_projection: Projection = game.get_camera_projection() if game != null else Projection.IDENTITY
		var near: float = game.near if game != null else view.near
		var far: float = game.far if game != null else view.far
		var aim_at := center
		var distance := 0.0
		var units := 0.0
		var shot := {}
		if orthographic:
			var height := maxf(high.y - low.y, (high.x - low.x) / aspect) / fill
			if height <= 0.0:
				height = 2.0 / game_projection.y.y
			aim_at = center + right * (low.x + high.x) * 0.5 + up * (low.y + high.y) * 0.5
			# In front of the bounds by their own largest extent: geometry right
			# in front of the node is drawn, the rest of the level between the
			# game's camera and the node is not.
			var clearance := maxf(maxf(high.x - low.x, high.y - low.y), high.z - low.z)
			distance = -low.z + (clearance if clearance > 0.0 else height) + near
			view.projection = Camera3D.PROJECTION_ORTHOGONAL
			view.keep_aspect = Camera3D.KEEP_HEIGHT
			view.size = height
			units = height / size.y
			shot = {"projection": "orthographic", "size": snappedf(height, 0.0001)}
		else:
			var tan_half := (1.0 / game_projection.y.y) if game != null else tan(deg_to_rad(_default_fov) * 0.5)
			if count > 0:
				var tan_v := tan_half * fill
				var tan_h := tan_half * aspect * fill
				distance = near - low.z
				for axes in along:
					distance = maxf(distance, maxf(absf(axes.x) / tan_h, absf(axes.y) / tan_v) - axes.z)
			else:
				distance = game.global_position.distance_to(center)
			view.projection = Camera3D.PROJECTION_PERSPECTIVE
			view.keep_aspect = Camera3D.KEEP_HEIGHT
			view.fov = rad_to_deg(2.0 * atan(tan_half))
			units = 2.0 * distance * tan_half / size.y
			shot = {"projection": "perspective", "fov": snappedf(view.fov, 0.01)}
		far = maxf(far, 2.0 * (distance + high.z))
		var position := aim_at - forward * distance
		view.near = near
		view.far = far
		if game != null:
			view.cull_mask = game.cull_mask
			view.environment = game.environment
			view.compositor = game.compositor
		var physical := view.attributes as CameraAttributesPhysical
		if physical != null:
			physical.frustum_focus_distance = distance
			physical.frustum_near = near
			physical.frustum_far = far
		view.transform = Transform3D(basis, position)
		_game_camera_path = str(game.get_path()) if game != null else ""
		var looking := _angles_of(basis)
		shot.merge({
			"position": _vector(position),
			"forward": _vector(forward, 0.0001),
			"right": _vector(right, 0.0001),
			"up": _vector(up, 0.0001),
			"center": _vector(aim_at),
			"distance": snappedf(distance, 0.001),
			"yaw": snappedf(looking.x, 0.01),
			"pitch": snappedf(looking.y, 0.01),
			"asked": angles.keys(),
			"near": snappedf(near, 0.0001),
			"far": snappedf(far, 0.001),
			"units_per_pixel": snappedf(units, 0.000001),
		})
		var bounds := {"point": _vector(center)}
		if count > 0:
			bounds = {"position": _vector(box.position), "size": _vector(box.size), "from": count}
			if measured.get("hidden", false):
				bounds["hidden"] = true
		framed = {"bounds": bounds, "camera": shot}

	## Frames the rect the node's CanvasItems draw on the world canvas: the
	## Camera2D at its centre, zoomed until it fits. With no rect, the view is
	## centred on the node at the game's own zoom.
	func _aim_2d() -> void:
		var view := camera as Camera2D
		var game_view := subject.get_viewport()
		var measured := _rects(game_view.find_world_2d().canvas, game_view.canvas_cull_mask)
		var count: int = measured["count"]
		var rect: Rect2 = measured["rect"]
		var fill := 1.0 - 2.0 * margin
		var center := Vector2.ZERO
		var zoom := 0.0
		if count > 0:
			center = rect.get_center()
			if rect.size.x > 0.0:
				zoom = size.x * fill / rect.size.x
			if rect.size.y > 0.0:
				var fits := size.y * fill / rect.size.y
				zoom = fits if zoom <= 0.0 else minf(zoom, fits)
		elif measured["point"] != null:
			center = measured["point"]
		else:
			_cannot = "Nothing under %s is drawn in the 2D world any more, so there is nothing to frame." % path
			return
		if zoom <= 0.0:
			# As much of the world across as the game's own viewport shows.
			var shown := game_view.get_visible_rect().size.x / absf(game_view.canvas_transform.get_scale().x)
			zoom = size.x / shown
		view.position = center
		view.zoom = Vector2(zoom, zoom)
		view.force_update_scroll()
		var game: Camera2D = game_view.get_camera_2d()
		_game_camera_path = str(game.get_path()) if game != null else ""
		var bounds := {"point": _vector(center)}
		if count > 0:
			bounds = {"position": _vector(rect.position), "size": _vector(rect.size), "from": count}
			if measured.get("hidden", false):
				bounds["hidden"] = true
		framed = {
			"bounds": bounds,
			"camera": {"position": _vector(center), "zoom": snappedf(zoom, 0.000001), "units_per_pixel": snappedf(1.0 / zoom, 0.000001)},
		}

	## Where the view looks: the game camera's own basis, or yaw and pitch,
	## each the one asked for or else the game camera's.
	func _basis(game: Camera3D) -> Basis:
		if angles.is_empty() and game != null:
			return game.global_transform.basis.orthonormalized()
		var own := _angles_of(game.global_transform.basis) if game != null else Vector2.ZERO
		var yaw: float = angles.get("yaw", own.x)
		var pitch: float = angles.get("pitch", own.y)
		return Basis.from_euler(Vector3(deg_to_rad(pitch), deg_to_rad(yaw), 0.0))

	## The bounds, in world space, of the geometry under the node that the
	## game camera draws (visible, on a layer its cull_mask has):
	## {box, count, hidden?}. With none drawn it is every GeometryInstance3D
	## under it, and `hidden` says so. Another world (a SubViewport under it)
	## is not this one, and is left out.
	func _geometry(cull_mask: int) -> Dictionary:
		var drawn := {"count": 0, "box": AABB()}
		var any := {"count": 0, "box": AABB()}
		var pending: Array[Node] = [subject]
		while not pending.is_empty():
			var node: Node = pending.pop_back()
			if node is GeometryInstance3D:
				var geometry := node as GeometryInstance3D
				var box: AABB = geometry.global_transform * geometry.get_aabb()
				_grow(any, box)
				if geometry.is_visible_in_tree() and (geometry.layers & cull_mask) != 0:
					_grow(drawn, box)
			if node is Viewport and node != subject:
				continue
			pending.append_array(node.get_children())
		if drawn["count"] > 0:
			return drawn
		any["hidden"] = any["count"] > 0
		return any

	## The rect, in the game's 2D coordinates, of the CanvasItems under the
	## node drawn on the world canvas: {rect, count, hidden?, point}. An item's
	## rect is the one Godot's 2D editor selects it by (_edit_get_rect, which a
	## debug run has); a TileMapLayer's is the cells it uses. Only the items the
	## game's viewport shows count (visible, on a visibility layer its
	## canvas_cull_mask has); with none shown it is every one, and `hidden` says
	## so. `point` is where the node is, for one with no rect.
	func _rects(canvas: RID, cull_mask: int) -> Dictionary:
		var shown := {"count": 0, "rect": Rect2()}
		var any := {"count": 0, "rect": Rect2()}
		var point: Variant = null
		var pending: Array[Node] = [subject]
		while not pending.is_empty():
			var node: Node = pending.pop_back()
			if node is CanvasItem and (node as CanvasItem).get_canvas() == canvas:
				var item := node as CanvasItem
				if point == null:
					point = _position_of(item)
				var local: Variant = _local_rect(item)
				if local != null:
					var rect: Rect2 = item.get_global_transform() * (local as Rect2)
					_grow(any, rect, "rect")
					if item.is_visible_in_tree() and (item.visibility_layer & cull_mask) != 0:
						_grow(shown, rect, "rect")
			if node is Viewport and node != subject:
				continue
			pending.append_array(node.get_children())
		var out := shown
		if shown["count"] == 0:
			out = any
			out["hidden"] = any["count"] > 0
		out["point"] = point
		return out

	static func _grow(into: Dictionary, bounds: Variant, key := "box") -> void:
		into[key] = bounds if into["count"] == 0 else into[key].merge(bounds)
		into["count"] += 1

	static func _local_rect(item: CanvasItem) -> Variant:
		# TileMapLayer is Godot 4.3's: reached by name, so this compiles before it.
		if item.is_class("TileMapLayer"):
			var used: Rect2i = item.call(&"get_used_rect")
			var tiles: TileSet = item.get(&"tile_set")
			if tiles == null or used.size == Vector2i.ZERO:
				return null
			var half := Vector2(tiles.tile_size) * 0.5
			var first: Vector2 = item.call(&"map_to_local", used.position)
			var last: Vector2 = item.call(&"map_to_local", used.end - Vector2i.ONE)
			return Rect2(first - half, Vector2.ZERO).expand(last + half)
		if item.has_method("_edit_use_rect") and item.call("_edit_use_rect"):
			return item.call("_edit_get_rect")
		return null

	static func _position_of(item: CanvasItem) -> Vector2:
		if item is Control:
			return (item as Control).get_global_rect().get_center()
		return item.get_global_transform().origin

	## "3d" for a Node3D, or a node with a GeometryInstance3D under it; "2d" for
	## a CanvasItem drawn on the world canvas, or a node with one under it;
	## "interface" for a CanvasItem drawn on a CanvasLayer; empty for none.
	static func _kind_of(node: Node, world_canvas: RID) -> String:
		if node is Node3D:
			return "3d"
		if node is CanvasItem:
			return "2d" if (node as CanvasItem).get_canvas() == world_canvas else "interface"
		var drawn_2d := false
		var pending: Array[Node] = [node]
		while not pending.is_empty():
			var next: Node = pending.pop_back()
			if next is GeometryInstance3D:
				return "3d"
			if next is CanvasItem and (next as CanvasItem).get_canvas() == world_canvas:
				drawn_2d = true
			if next is Viewport and next != node:
				continue
			pending.append_array(next.get_children())
		return "2d" if drawn_2d else ""

	## The game frame's size (the texture of the viewport the node is drawn
	## in), or with `max_size` that many pixels on its longest side at the
	## frame's aspect, larger than the frame when asked.
	static func _size_of(game_view: Viewport, max_size: int) -> Vector2i:
		var frame := Vector2(FrameHold.frame_size(game_view))
		if frame.x < 1.0 or frame.y < 1.0:
			frame = game_view.get_visible_rect().size
		if frame.x < 1.0 or frame.y < 1.0:
			return Vector2i.ZERO
		if max_size > 0:
			frame *= float(max_size) / maxf(frame.x, frame.y)
		return Vector2i(clampi(roundi(frame.x), 1, MOST_SIZE), clampi(roundi(frame.y), 1, MOST_SIZE))

	## The yaw and pitch, in degrees, of the direction `basis` looks along, as
	## a Camera3D's rotation_degrees.y and .x.
	static func _angles_of(basis: Basis) -> Vector2:
		var forward := -basis.orthonormalized().z
		return Vector2(rad_to_deg(atan2(-forward.x, -forward.z)), rad_to_deg(asin(clampf(forward.y, -1.0, 1.0))))

	static func _vector(value: Variant, step := 0.001) -> Array:
		var out := []
		if value is Vector2:
			out = [value.x, value.y]
		else:
			out = [value.x, value.y, value.z]
		for index in out.size():
			out[index] = snappedf(out[index], step)
		return out


## The frame the root viewport renders, held for one picture: at a render
## size, its 3D at a render scale, and with nodes of the game hidden. The
## settings and nodes it changes are put back as they were by release.
##
## A render size is held the way a player whose window is that size sees the
## game wherever the game's window takes that size. A game whose stretch mode
## is not viewport (canvas_items, or disabled) has its root window sized to
## the frame, its own stretch mode, design size and stretch scale kept, so its
## 2D and UI are laid out as they are in a window that size: a canvas_items
## HUD at its design scale, a 2D view framed as it plays. A canvas_items
## aspect that would leave bars in a frame of another shape widens or heightens
## the layout instead (expand). The window is put back to its own size after.
##
## A game in the editor's Game screen cannot size its own window: Godot
## refuses a size from an embedded game, and the app sizes that window. Asked
## with `app_sizes_window`, such a game answers the size the window is to be
## (`window_wanted`) and holds nothing; asked again with `app_sized_window`,
## the Game screen's own size, once the app has sized it, it takes the window
## at the frame's size as the game's own sizing does, and the app puts it back.
##
## Otherwise the root viewport is held as a Play started with that render_size
## holds it: stretch mode viewport at the frame's size, scale 1, which lays the
## 2D and UI out at the frame's size. That is every viewport game, a game in
## the editor's Game screen whose window the app did not size, and a window
## that does not take the size. When that layout is not the one a player's
## window of the frame's size gives, the answer says what that one is
## (`player_layout`).
class FrameHold:
	extends RefCounted

	## What was asked: zero for the frame's own size; the size held when no
	## Camera3D is current; 0 for the game's own 3D scale; the nodes to hide.
	var size := Vector2i.ZERO
	var size_2d := Vector2i.ZERO
	var scale := 0.0
	var hide_asked: Array[Node] = []
	## Whether the app sizes the window when the game is in the editor's Game
	## screen, and the Game screen's own size once it has.
	var app_sizes := false
	var app_sized := Vector2i.ZERO
	var _root: Window = null
	## The root's content scale and 3D scaling as they were, when changed.
	var _content: Array = []
	var _scaling: Array = []
	## The root window's size and aspect as they were, while it is sized to the
	## frame (and whether the frame settled with it so); the Play shell, which
	## keeps a background run's window at its own size, is told for as long.
	var _window_was := Vector2i.ZERO
	var _aspect_was := Window.CONTENT_SCALE_ASPECT_IGNORE
	var _by_window := false
	var _by_app := false
	var _window_sized := false
	var _shell: Node = null
	## Why the window was not sized to the frame when it was tried, and the
	## game's own stretch mode, read before the hold changed anything.
	var _window_refused := ""
	var _own_mode := Window.CONTENT_SCALE_MODE_DISABLED
	var _player_layout := Vector2i.ZERO
	var _hidden: Array[Node] = []
	var _hidden_paths := PackedStringArray()
	var _was_size := Vector2i.ZERO
	var _held_size := Vector2i.ZERO
	var _held_scale := 1.0
	var _held_mode := Viewport.SCALING_3D_MODE_BILINEAR
	var _draws_3d := false
	var _for_2d := false
	var _settled := 0
	var _auto_exposure := false

	## Whether `params` asks for anything this holds.
	static func asked(params: Dictionary) -> bool:
		for key in ["render_size", "render_size_2d", "render_scale", "hide"]:
			if params.get(key) != null:
				return true
		return false

	## `[width, height]` of whole pixels from 1 to MOST_SIZE; null for anything else.
	static func size_asked(value: Variant) -> Variant:
		if not (value is Array) or (value as Array).size() != 2:
			return null
		var sides := []
		for side in value:
			if not (side is int or side is float) or not is_equal_approx(float(side), roundf(float(side))):
				return null
			if roundi(float(side)) < 1 or roundi(float(side)) > MOST_SIZE:
				return null
			sides.append(roundi(float(side)))
		return Vector2i(sides[0], sides[1])

	## Reads what `params` asks for and finds each node `hide` names, changing
	## nothing: null when it can be held, else the failure that says why.
	func take(params: Dictionary, agent: Node) -> Variant:
		for key in ["render_size", "render_size_2d"]:
			if params.get(key) == null:
				continue
			var side: Variant = size_asked(params[key])
			if side == null:
				return agent.failure("bad_request", "Pass %s as [width, height] in whole pixels from 1 to %d, such as [1920, 1080]. Nothing was pictured." % [key, MOST_SIZE])
			if key == "render_size":
				size = side
			else:
				size_2d = side
		if params.get("render_scale") != null:
			var given: Variant = params["render_scale"]
			if not (given is float or given is int) or float(given) < RENDER_SCALE_LEAST or float(given) > RENDER_SCALE_MOST:
				return agent.failure("bad_value", "render_scale is how many times the frame's pixels the 3D is drawn at on each side, from %d to %d, such as 2. Nothing was pictured." % [roundi(RENDER_SCALE_LEAST), roundi(RENDER_SCALE_MOST)])
			scale = float(given)
		app_sizes = params.get("app_sizes_window") == true
		if params.get("app_sized_window") != null:
			var screen: Variant = size_asked(params["app_sized_window"])
			if screen == null:
				return agent.failure("bad_request", "Pass app_sized_window as the Game screen's own [width, height] in whole pixels. Nothing was pictured.")
			app_sized = screen
		var names: Variant = params.get("hide")
		if names == null:
			return null
		if not (names is Array) or (names as Array).size() > HIDE_MOST:
			return agent.failure("bad_request", "Pass hide as a list of at most %d node paths, such as [\"HUD/Toasts\"]. Nothing was pictured." % HIDE_MOST)
		var reader: Object = agent.handler("tree")
		if reader == null and not (names as Array).is_empty():
			return agent.failure("unknown_method", "This game has no tree handler staged, so it cannot find the nodes to hide. Press Play again.")
		for named in names:
			var found: Variant = reader.resolve_node(str(named).strip_edges())
			if Codec.is_error(found):
				var body: Dictionary = Codec.error_body(found)
				return agent.failure(str(body["code"]), "%s Nothing was pictured." % body["message"])
			var node := found as Node
			if not ("visible" in node):
				return agent.failure("bad_value", "%s (%s) has no visible property to hide it by: name a CanvasItem, a CanvasLayer or a Node3D. Nothing was pictured." % [node.get_path(), node.get_class()])
			hide_asked.append(node)
		return null

	## Holds the frame as asked, then has it drawn until it has settled at the
	## new size and scale, through `pictures`.
	func apply(pictures: Object, agent: Node) -> void:
		_root = agent.get_tree().root
		_was_size = frame_size(_root)
		var camera := _root.get_camera_3d()
		_draws_3d = camera != null
		var wanted := _wanted(_root)
		_for_2d = not _draws_3d and size_2d != Vector2i.ZERO
		if wanted != Vector2i.ZERO and app_sized != Vector2i.ZERO and _root.content_scale_mode != Window.CONTENT_SCALE_MODE_VIEWPORT:
			# The window the app sized may have its size already: the frame
			# it is held from is the Game screen's.
			_own_mode = _root.content_scale_mode
			_was_size = app_sized
			_player_layout = player_layout(_root, wanted)
			if not await _take_the_apps_window(wanted, pictures):
				_hold_the_content(wanted)
		elif wanted != Vector2i.ZERO and wanted != _was_size:
			_own_mode = _root.content_scale_mode
			_player_layout = player_layout(_root, wanted)
			if _own_mode == Window.CONTENT_SCALE_MODE_VIEWPORT or not _size_the_window(wanted, agent):
				_hold_the_content(wanted)
		if scale > 0.0 and (_root.scaling_3d_mode != Viewport.SCALING_3D_MODE_BILINEAR or not is_equal_approx(_root.scaling_3d_scale, scale)):
			_scaling = [_root.scaling_3d_mode, _root.scaling_3d_scale]
			# Bilinear filtering uses this frame alone, as a temporal upscaler
			# would not on a frame drawn at a new size.
			_root.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			_root.scaling_3d_scale = scale
		for node in hide_asked:
			if is_instance_valid(node) and node.get("visible") == true:
				node.set("visible", false)
				_hidden.append(node)
				_hidden_paths.append(str(node.get_path()))
		if _by_window or not _content.is_empty() or not _scaling.is_empty():
			_settled = HOLD_SETTLE_FRAMES
			if _root.use_taa:
				_settled += HOLD_TAA_FRAMES
			if camera != null:
				var world := _root.find_world_3d()
				var environment: Environment = camera.environment if camera.environment != null else (world.environment if world != null else null)
				if environment == null and world != null:
					environment = world.fallback_environment
				if environment != null and environment.sdfgi_enabled:
					_settled += (int(ProjectSettings.get_setting(SDFGI_CONVERGE_SETTING)) + 1) * SDFGI_FRAMES_PER_STEP
				var attributes: CameraAttributes = camera.attributes if camera.attributes != null else (world.camera_attributes if world != null else null)
				_auto_exposure = attributes != null and attributes.auto_exposure_enabled
		var drawn := 0
		while drawn < _settled:
			await pictures.drawn_frame()
			drawn += 1
			# A window that did not keep the size it was given (the system's
			# limits, or something in the game putting it back) shows it by the
			# first frame drawn after; the frame is then held as a render_size
			# Play holds it, and settles at that size as long as at any other.
			if drawn == 1 and _by_window and frame_size(_root) != wanted:
				_window_refused = "window"
				_put_the_window_back()
				_hold_the_content(wanted)
				_settled += 1
		_held_size = frame_size(_root)
		_window_sized = _by_window
		_held_scale = _root.scaling_3d_scale
		_held_mode = _root.scaling_3d_mode

	## The frame's size: `size_2d` when no Camera3D is current and one was
	## asked for, else `size`; zero for the frame's own.
	func _wanted(root: Window) -> Vector2i:
		if root.get_camera_3d() == null and size_2d != Vector2i.ZERO:
			return size_2d
		return size

	## The size the app is to give the window, when it sizes it: a game in the
	## editor's Game screen whose stretch mode is not viewport, asked for a
	## frame of another size than it renders, with `app_sizes_window`. Zero
	## otherwise, and the frame is held as it is without the app.
	func window_wanted(agent: Node) -> Vector2i:
		if not app_sizes or app_sized != Vector2i.ZERO:
			return Vector2i.ZERO
		var root: Window = agent.get_tree().root
		var wanted := _wanted(root)
		if wanted == Vector2i.ZERO or wanted == frame_size(root) or root.content_scale_mode == Window.CONTENT_SCALE_MODE_VIEWPORT:
			return Vector2i.ZERO
		if not (Engine.has_method("is_embedded_in_editor") and bool(Engine.call("is_embedded_in_editor"))):
			return Vector2i.ZERO
		return wanted

	## Takes the window the app sized to `wanted`, the game's stretch kept as
	## `_size_the_window` keeps it: true once the root has that size, within
	## WINDOW_ARRIVES_FRAMES. The app puts the window back after.
	func _take_the_apps_window(wanted: Vector2i, pictures: Object) -> bool:
		_window_was = app_sized
		_aspect_was = _root.content_scale_aspect
		if _root.content_scale_mode == Window.CONTENT_SCALE_MODE_CANVAS_ITEMS and _aspect_was != Window.CONTENT_SCALE_ASPECT_IGNORE:
			_root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
		var waited := 0
		while _root.size != wanted and waited < WINDOW_ARRIVES_FRAMES:
			await pictures.drawn_frame()
			waited += 1
		if _root.size == wanted:
			_by_window = true
			_by_app = true
			return true
		_root.content_scale_aspect = _aspect_was
		_window_refused = "game_screen"
		return false

	## Sizes the root window to `wanted`, the game's stretch kept: true when it
	## took the size. A game in the editor's Game screen cannot size its own
	## window, and the size it asked for is not taken.
	func _size_the_window(wanted: Vector2i, agent: Node) -> bool:
		_window_was = _root.size
		_aspect_was = _root.content_scale_aspect
		var time: Object = agent.handler("time")
		_shell = time.shell() if time != null else null
		if _shell != null and _shell.has_method("hold_window_for_picture"):
			_shell.hold_window_for_picture(wanted)
		if _root.content_scale_mode == Window.CONTENT_SCALE_MODE_CANVAS_ITEMS and _aspect_was != Window.CONTENT_SCALE_ASPECT_IGNORE:
			_root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
		_root.size = wanted
		_by_window = true
		if _root.size == wanted:
			return true
		var embedded: bool = Engine.has_method("is_embedded_in_editor") and bool(Engine.call("is_embedded_in_editor"))
		_window_refused = "game_screen" if embedded else "window"
		_put_the_window_back()
		return false

	## The root window back at its own size and aspect, and the Play shell told.
	func _put_the_window_back() -> void:
		if not _by_window:
			return
		_by_window = false
		_root.content_scale_aspect = _aspect_was
		# The app puts back a window it sized.
		if _by_app:
			return
		_root.size = _window_was
		if _shell != null and is_instance_valid(_shell) and _shell.has_method("hold_window_for_picture"):
			_shell.hold_window_for_picture(Vector2i.ZERO)

	## The root viewport at `wanted` as a Play started with that render_size
	## holds it.
	func _hold_the_content(wanted: Vector2i) -> void:
		_content = [_root.content_scale_mode, _root.content_scale_aspect, _root.content_scale_stretch, _root.content_scale_factor, _root.content_scale_size]
		_root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
		_root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
		_root.content_scale_stretch = Window.CONTENT_SCALE_STRETCH_FRACTIONAL
		_root.content_scale_factor = 1.0
		_root.content_scale_size = wanted

	## The Game screen's size while the window is sized to the frame; zero
	## when it is not.
	func game_screen() -> Vector2i:
		return _window_was if _by_window else Vector2i.ZERO

	## The pixels `viewport` renders its frame at. A canvas_items root's
	## ViewportTexture.get_size() is not that: it carries the 2D stretch a
	## second time (a 1280x720 window over a 1152x648 design says 1423x801), so
	## the size is read off the render target where the renderer has one, and
	## off the drawn image where it does not.
	static func frame_size(viewport: Viewport) -> Vector2i:
		var texture := viewport.get_texture()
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

	## The size a window of `frame`'s size lays the 2D and UI of `root` out at
	## under the root's own stretch: the window divided by the stretch scale
	## when stretch is disabled; the design size, widened or heightened to the
	## frame's shape as its aspect allows, divided by the stretch scale
	## otherwise.
	static func player_layout(root: Window, frame: Vector2i) -> Vector2i:
		var factor := maxf(root.content_scale_factor, 0.001)
		var design := Vector2(root.content_scale_size)
		if root.content_scale_mode == Window.CONTENT_SCALE_MODE_DISABLED or design.x < 1.0 or design.y < 1.0:
			return Vector2i((Vector2(frame) / factor).round())
		var shape := float(frame.x) / float(frame.y)
		var aspect := root.content_scale_aspect
		if not is_equal_approx(shape, design.aspect()):
			var wider := shape > design.aspect()
			if wider and (aspect == Window.CONTENT_SCALE_ASPECT_EXPAND or aspect == Window.CONTENT_SCALE_ASPECT_KEEP_HEIGHT):
				design.x = design.y * shape
			elif not wider and (aspect == Window.CONTENT_SCALE_ASPECT_EXPAND or aspect == Window.CONTENT_SCALE_ASPECT_KEEP_WIDTH):
				design.y = design.x / shape
		return Vector2i((design / factor).round())

	## Puts back what apply changed: the window's size, the content scale, the
	## 3D scaling, and each node it hid that is still hidden.
	func release() -> void:
		if _root == null or not is_instance_valid(_root):
			return
		_put_the_window_back()
		if not _content.is_empty():
			_root.content_scale_mode = _content[0]
			_root.content_scale_aspect = _content[1]
			_root.content_scale_stretch = _content[2]
			_root.content_scale_factor = _content[3]
			_root.content_scale_size = _content[4]
		if not _scaling.is_empty():
			_root.scaling_3d_mode = _scaling[0]
			_root.scaling_3d_scale = _scaling[1]
		for node in _hidden:
			if is_instance_valid(node) and node.get("visible") == false:
				node.set("visible", true)
		_hidden.clear()

	## What the picture was drawn with, for its answer: the frame's size and
	## the 3D render scale and mode, what each was before when changed, how a
	## size was held (the window sized to it, or the content scale, and then
	## the layout a player's window of that size gives when it is another), the
	## frames drawn to settle, and the nodes hidden.
	func said() -> Dictionary:
		var modes := {
			Viewport.SCALING_3D_MODE_BILINEAR: "bilinear",
			Viewport.SCALING_3D_MODE_FSR: "fsr",
			Viewport.SCALING_3D_MODE_FSR2: "fsr2",
		}
		var stretch_modes := {
			Window.CONTENT_SCALE_MODE_DISABLED: "disabled",
			Window.CONTENT_SCALE_MODE_CANVAS_ITEMS: "canvas_items",
			Window.CONTENT_SCALE_MODE_VIEWPORT: "viewport",
		}
		var out := {
			"render_size": [_held_size.x, _held_size.y],
			"render_scale": snappedf(_held_scale, 0.001),
			"scaling_3d_mode": modes.get(_held_mode, str(_held_mode)),
			"draws_3d": _draws_3d,
		}
		if _window_sized or not _content.is_empty():
			out["size_was"] = [_was_size.x, _was_size.y]
			out["stretch_mode"] = stretch_modes.get(_own_mode, str(_own_mode))
		if _window_sized:
			out["window_sized"] = true
			if _by_app:
				out["window_sized_by_app"] = true
		if not _window_refused.is_empty():
			out["window_refused"] = _window_refused
		if not _content.is_empty() and _player_layout != _held_size:
			out["player_layout"] = [_player_layout.x, _player_layout.y]
		if _for_2d:
			out["size_for_2d"] = true
		if not _scaling.is_empty():
			out["render_scale_was"] = snappedf(float(_scaling[1]), 0.001)
			out["scaling_3d_mode_was"] = modes.get(_scaling[0], str(_scaling[0]))
		if _settled > 0:
			out["settled_frames"] = _settled
		if _auto_exposure:
			out["auto_exposure"] = true
		if not _hidden_paths.is_empty():
			out["hidden"] = Array(_hidden_paths)
		return out


## One drawn frame's moment of the game and the nodes read on it, taken while
## that frame is the game's state, for the picture of it to carry.
class Moment:
	extends RefCounted

	var _time: Object
	var _reader: Object
	var _reads: Array
	var _at: Variant = null
	var _read: Variant = null

	func _init(time: Object, reader: Object, reads: Array) -> void:
		_time = time
		_reader = reader
		_reads = reads

	## Reads the moment and the nodes now; a later take replaces an earlier
	## one, so the last frame waited on is the one kept.
	func take() -> void:
		if _time != null:
			_at = _time.stamp()
		if not _reads.is_empty() and _reader != null:
			_read = _reader.read_now(_reads)

	## The picture with the moment it is of and what was read on it.
	func onto(picture: Dictionary) -> Dictionary:
		if _at != null:
			picture["at"] = _at
		if _read != null:
			picture["read"] = _read
		return picture
