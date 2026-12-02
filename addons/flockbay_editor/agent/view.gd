@tool
extends RefCounted
## A picture of the editor's 3D or 2D view at its current camera, pan and
## zoom: the scene as the creator sees it.
##
## It never switches the creator's screen. A view that is not showing is not
## being drawn, and a picture of it would be an old frame passed off as now,
## so it says which screen the creator is on instead.
##
## With `camera`, the picture is drawn by a camera of this handler's own, in a
## SubViewport that shares the edited scene's World3D or World2D, on whatever
## screen the creator is: the creator's view and camera do not move, and the
## editor's gizmos, on render layers above the twenty a camera draws by
## default, are not in it. In 3D `{position, look_at, fov}`, or `{frame,
## yaw, pitch, margin, fov}`: the bounds of every VisualInstance3D under the
## framed node, seen along yaw and pitch (a Camera3D's rotation_degrees.y and
## .x) and moved back until they fit with `margin` of the picture round
## them. In 2D `{center, zoom}`, or `{frame, margin}`: a node's drawn rect,
## fitted. The answer says the camera it used, to move it from there.

const FbAgent := preload("agent.gd")
const FbCompat := preload("../editor_compat.gd")

const TOPIC := "view"
## The verbs that change nothing before their last wait: a request for one
## that Godot cancelled is asked again (`agent.gd`).
const ASK_AGAIN := ["screenshot"]
const DEFAULT_MAX_SIZE := 1280
## A picture stays in the chat's history and travels with every later model
## request, so it goes as JPEG: a rendered view is several times smaller than
## as PNG, with nothing lost that a model reads.
const JPEG_QUALITY := 0.85
## How long a drawn frame is waited for before one is drawn here.
const FRESH_FRAME_WAIT_MSEC := 500
## A camera picture's framing: the share of the picture left round the
## framed node on each side, and the vertical field of view unless named.
const MARGIN_DEFAULT := 0.1
const MARGIN_MOST := 0.45
const FOV_DEFAULT := 60.0
## Frames a camera picture is given to be drawn.
const CAMERA_DRAWS := 2
const CAMERA_FRAMES_MOST := 240

var _host: EditorPlugin


func _init(host: EditorPlugin) -> void:
	_host = host


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"screenshot":
			return await screenshot(params)
	return FbAgent.failure("unknown_method", "The editor has no view picture called %s." % verb)


## `{image, mime, width, height, source_width, source_height, scale, view, scene}`.
func screenshot(params: Dictionary) -> Variant:
	if DisplayServer.get_name() == "headless":
		return FbAgent.failure("no_window", "This editor runs without a window, so it draws nothing to take a picture of.")
	if params.get("camera") != null:
		return await _camera_picture(params)
	var showing := _screen_showing()
	var wanted := str(params.get("view", "auto")).to_upper()
	if wanted not in ["2D", "3D"]:
		wanted = showing
	if wanted != showing or wanted not in ["2D", "3D"]:
		var what := "a %s view" % wanted if wanted in ["2D", "3D"] else "the 2D or 3D view"
		return FbAgent.failure("view_not_showing", "The creator is on the %s screen, so %s is not being drawn. Pass camera to picture the scene through a camera of your own, which works on any screen; or ask them to look at it, or use flockbay_game_screenshot while the game runs." % [showing if not showing.is_empty() else "another", what])
	await _await_fresh_frame()
	var viewport: SubViewport = EditorInterface.get_editor_viewport_3d(0) if wanted == "3D" else EditorInterface.get_editor_viewport_2d()
	var texture := viewport.get_texture() if viewport != null else null
	var image := texture.get_image() if texture != null else null
	if image == null or image.is_empty():
		return FbAgent.failure("picture_empty", "The editor's %s view gave no picture." % wanted)
	var png := str(params.get("format", "jpeg")).strip_edges().to_lower() == "png"
	var picture := encode(image, clampi(int(params.get("max_size", DEFAULT_MAX_SIZE)), 64, 1920), png)
	var root := EditorInterface.get_edited_scene_root()
	picture["view"] = wanted
	picture["scene"] = root.scene_file_path if root != null else ""
	return picture


## A picture of the edited scene through a camera of this handler's own.
func _camera_picture(params: Dictionary) -> Variant:
	var spec: Variant = params["camera"]
	if not (spec is Dictionary):
		return FbAgent.failure("bad_request", "camera is an object: {\"position\": [0, 5, 10], \"look_at\": [0, 0, 0]}, {\"frame\": \"Level/House\", \"yaw\": 45, \"pitch\": -30}, or in 2D {\"center\": [0, 0], \"zoom\": 1}.")
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return FbAgent.failure("no_scene", "No scene is open in the editor, so there is nothing to picture. Open one with flockbay_scene_open.")
	var asked: Dictionary = spec
	var framed: Node = null
	if asked.has("frame"):
		var path := str(asked["frame"])
		framed = root if path in [".", "", str(root.name)] else root.get_node_or_null(NodePath(path))
		if framed == null:
			return FbAgent.failure("not_found", "The scene %s has no node at %s. Paths are from its root, such as Level/House; flockbay_scene_tree lists them." % [root.scene_file_path, path])
	var margin := MARGIN_DEFAULT
	if asked.has("margin"):
		var given: Variant = asked["margin"]
		if not (given is int or given is float) or float(given) < 0.0 or float(given) > MARGIN_MOST:
			return FbAgent.failure("bad_value", "margin is the share of the picture left round the node on each side, from 0 to %s, such as 0.1." % MARGIN_MOST)
		margin = float(given)
	var max_size := clampi(int(params.get("max_size", DEFAULT_MAX_SIZE)), 64, 1920)
	var size := Vector2i(max_size, maxi(1, roundi(max_size * 9.0 / 16.0)))
	var two_d: bool = asked.has("center") or asked.has("zoom") or (framed != null and framed is CanvasItem) \
		or (framed == null and not asked.has("position") and root is CanvasItem)
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var used: Variant = _aim_2d(viewport, root, asked, framed, margin) if two_d else _aim_3d(viewport, root, asked, framed, margin)
	if used is String:
		viewport.free()
		return FbAgent.failure("bad_value", used)
	EditorInterface.get_base_control().add_child(viewport)
	var camera: Node = viewport.get_child(0)
	if camera is Camera3D:
		(camera as Camera3D).make_current()
	elif camera is Camera2D:
		(camera as Camera2D).make_current()
	var draws := {"count": 0}
	var on_draw := func() -> void: draws["count"] += 1
	RenderingServer.frame_post_draw.connect(on_draw)
	var tree := _host.get_tree()
	var frames := 0
	while int(draws["count"]) < CAMERA_DRAWS and frames < CAMERA_FRAMES_MOST:
		await tree.process_frame
		frames += 1
	RenderingServer.frame_post_draw.disconnect(on_draw)
	var image := viewport.get_texture().get_image()
	viewport.queue_free()
	if image == null or image.is_empty():
		return FbAgent.failure("picture_empty", "The camera gave no picture: the editor drew no frame. Bring the editor's window up and ask again.")
	var picture := encode(image, max_size)
	picture["view"] = "2D" if two_d else "3D"
	picture["scene"] = root.scene_file_path
	picture["camera"] = used
	return picture


## Puts a Camera3D in the viewport, sharing the scene's world, aimed as asked.
## Answers the camera it used, or the words for what is wrong.
func _aim_3d(viewport: SubViewport, root: Node, asked: Dictionary, framed: Node, margin: float) -> Variant:
	var world: World3D = null
	if root is Node3D:
		world = (root as Node3D).get_world_3d()
	elif root.get_viewport() != null:
		world = root.get_viewport().find_world_3d()
	if world == null:
		return "The scene has no 3D world to look into."
	viewport.world_3d = world
	var camera := Camera3D.new()
	var fov := float(asked.get("fov", FOV_DEFAULT))
	if fov < 1.0 or fov > 179.0:
		return "fov is the vertical field of view in degrees, from 1 to 179, such as 60."
	camera.fov = fov
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	viewport.add_child(camera)
	if asked.has("position"):
		var position: Variant = _vector3(asked["position"])
		if position == null:
			return "position is [x, y, z] in the world, such as [0, 5, 10]."
		var target: Variant = _vector3(asked.get("look_at", [0, 0, 0]))
		if target == null:
			return "look_at is [x, y, z] in the world, such as [0, 0, 0]."
		if (target as Vector3).is_equal_approx(position):
			return "look_at is where the camera is; give it a point to look toward."
		var direction: Vector3 = (target - position).normalized()
		var up := Vector3.UP if absf(direction.dot(Vector3.UP)) < 0.999 else Vector3.BACK
		camera.transform = Transform3D(Basis.looking_at(direction, up), position)
		camera.far = maxf(camera.far, 2.0 * position.distance_to(target) + 100.0)
		return {"position": _triple(position), "look_at": _triple(target), "fov": fov}
	if framed == null:
		return "Give the camera position and look_at, or frame: a node to look at."
	if not (framed is Node3D):
		return "%s is not a 3D node, so a 3D camera cannot frame it." % framed.name
	var yaw := float(asked.get("yaw", 0.0))
	var pitch := float(asked.get("pitch", -20.0))
	if absf(pitch) > 90.0:
		return "pitch runs from -90 (looking straight down) to 90 (straight up)."
	var basis := Basis.from_euler(Vector3(deg_to_rad(pitch), deg_to_rad(yaw), 0.0))
	var right := basis.x
	var up_axis := basis.y
	var forward := -basis.z
	var box := AABB()
	var count := 0
	for visual in [framed] + framed.find_children("*", "VisualInstance3D", true, false):
		if visual is VisualInstance3D and (visual as VisualInstance3D).is_visible_in_tree():
			var bounds: AABB = (visual as VisualInstance3D).global_transform * (visual as VisualInstance3D).get_aabb()
			box = bounds if count == 0 else box.merge(bounds)
			count += 1
	var center: Vector3 = box.get_center() if count > 0 else (framed as Node3D).global_position
	var tan_half := tan(deg_to_rad(fov) * 0.5)
	var fill := 1.0 - 2.0 * margin
	var tan_v := tan_half * fill
	var tan_h := tan_half * float(viewport.size.x) / float(viewport.size.y) * fill
	var distance := 1.0
	var deepest := 0.0
	if count > 0:
		for index in 8:
			var offset: Vector3 = box.get_endpoint(index) - center
			var axes := Vector3(offset.dot(right), offset.dot(up_axis), offset.dot(forward))
			distance = maxf(distance, maxf(absf(axes.x) / tan_h, absf(axes.y) / tan_v) - axes.z)
			deepest = maxf(deepest, axes.z)
	var position := center - forward * distance
	camera.transform = Transform3D(basis, position)
	camera.near = 0.05
	camera.far = maxf(camera.far, 2.0 * (distance + deepest) + 100.0)
	return {"position": _triple(position), "look_at": _triple(center), "fov": fov, "yaw": yaw, "pitch": pitch, "frame": str(root.get_path_to(framed))}


## Puts a Camera2D in the viewport, sharing the scene's 2D world, aimed as
## asked. Answers the camera it used, or the words for what is wrong.
func _aim_2d(viewport: SubViewport, root: Node, asked: Dictionary, framed: Node, margin: float) -> Variant:
	if root.get_viewport() == null:
		return "The scene has no 2D world to look into."
	viewport.world_2d = root.get_viewport().world_2d
	var camera := Camera2D.new()
	viewport.add_child(camera)
	var center := Vector2.ZERO
	var zoom := float(asked.get("zoom", 1.0))
	if zoom <= 0.0:
		return "zoom is above 0: 1 draws a world unit as a pixel, 2 twice as large."
	if asked.has("center"):
		var given: Variant = asked["center"]
		if not (given is Array and (given as Array).size() == 2):
			return "center is [x, y] in the world, such as [0, 0]."
		center = Vector2(float(given[0]), float(given[1]))
	elif framed != null:
		var rect: Variant = _drawn_rect(framed)
		if rect != null:
			var area: Rect2 = rect
			center = area.get_center()
			if not asked.has("zoom") and area.size.x > 0.0 and area.size.y > 0.0:
				var fill := 1.0 - 2.0 * margin
				zoom = minf(viewport.size.x * fill / area.size.x, viewport.size.y * fill / area.size.y)
		elif framed is Node2D:
			center = (framed as Node2D).global_position
	camera.position = center
	camera.zoom = Vector2(zoom, zoom)
	var used := {"center": [snappedf(center.x, 0.001), snappedf(center.y, 0.001)], "zoom": snappedf(zoom, 0.0001)}
	if framed != null:
		used["frame"] = str(root.get_path_to(framed))
	return used


## The rect a 2D node and every CanvasItem under it draw in, in the world, or
## null when none says.
static func _drawn_rect(node: Node) -> Variant:
	var area: Variant = null
	for item in [node] + node.find_children("*", "CanvasItem", true, false):
		var rect: Variant = null
		if item is Control:
			rect = (item as Control).get_global_rect()
		elif item is CanvasItem and item.has_method("get_rect"):
			rect = (item as CanvasItem).get_global_transform() * (item.call("get_rect") as Rect2)
		if rect != null:
			area = rect if area == null else (area as Rect2).merge(rect)
	return area


static func _vector3(value: Variant) -> Variant:
	if value is Array and (value as Array).size() == 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return null


static func _triple(value: Vector3) -> Array:
	return [snappedf(value.x, 0.001), snappedf(value.y, 0.001), snappedf(value.z, 0.001)]


## Which screen the creator is looking at: "Game" when the host's Game screen
## shows, else the editor's own screen, found by its class under the main
## screen as Godot 4.7.2 names them.
func _screen_showing() -> String:
	if _host.has_method("is_playing") and _host.is_playing():
		return "Game"
	for child in FbCompat.editor_screens().get_children():
		if child is Control and (child as Control).visible:
			# The Script screen sits inside a WindowWrapper, so it can float.
			var named := child.get_class()
			if named == "WindowWrapper":
				for inner in child.get_children():
					if inner.get_class() == "ScriptEditor":
						named = "ScriptEditor"
			match named:
				"Node3DEditor":
					return "3D"
				"CanvasItemEditor":
					return "2D"
				"ScriptEditor":
					return "Script"
	return ""


## Scales `image` down to `max_size` on its longest side and returns it as a
## base64 JPEG, or a PNG with `png` (a picture the developer attaches to the
## chat, every pixel as drawn), with its type and the scale it was taken at.
static func encode(image: Image, max_size: int, png := false) -> Dictionary:
	var width := image.get_width()
	var height := image.get_height()
	var scale := 1.0
	var longest := maxi(width, height)
	if longest > max_size:
		scale = float(max_size) / float(longest)
		image.resize(maxi(1, roundi(width * scale)), maxi(1, roundi(height * scale)), Image.INTERPOLATE_LANCZOS)
	if image.get_format() != Image.FORMAT_RGB8:
		image.convert(Image.FORMAT_RGB8)
	return {
		"image": Marshalls.raw_to_base64(image.save_png_to_buffer() if png else image.save_jpg_to_buffer(JPEG_QUALITY)),
		"mime": "image/png" if png else "image/jpeg",
		"width": image.get_width(),
		"height": image.get_height(),
		"source_width": width,
		"source_height": height,
		"scale": scale,
	}


func _await_fresh_frame() -> void:
	var state := {"drawn": false}
	var mark := func() -> void: state["drawn"] = true
	RenderingServer.frame_post_draw.connect(mark, CONNECT_ONE_SHOT)
	var deadline := Time.get_ticks_msec() + FRESH_FRAME_WAIT_MSEC
	var tree := _host.get_tree()
	while not state["drawn"] and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	if not state["drawn"]:
		RenderingServer.frame_post_draw.disconnect(mark)
		RenderingServer.force_draw(false)

