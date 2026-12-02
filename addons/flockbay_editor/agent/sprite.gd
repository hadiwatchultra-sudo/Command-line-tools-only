@tool
extends RefCounted
## Sprite sheets into the game: `editor.sprite.read` and `editor.sprite.import`.
##
## read answers what `sprite_sheet.gd` finds in one or more sheets (the
## background it keys and the cells it cuts, numbered across the sheets in the
## order given), with a picture of each sheet boxed and numbered beside the
## same sheet keyed. It changes nothing.
##
## import cuts the frames the caller names from those cells and writes them as
## one lossless PNG beside a SpriteFrames file: one animation to a row of the
## PNG, every frame one size with one pivot, the sheets' own pixels with none
## resampled unless a frame height is asked for. The SpriteFrames file is
## replaced whole: one already at that path keeps its identity, so every node
## using it shows the new frames, and loses every animation it had. With a
## node, that AnimatedSprite2D or AnimatedSprite3D gets the SpriteFrames, or
## that Sprite2D or Sprite3D gets the PNG with its hframes and vframes, as one
## step of the editor's undo history, and the scene is saved. Every argument
## is checked before anything is written. The files written are not undone by
## Undo, as a new resource file is not. Flockbay's own files are refused
## (`policy.gd`).

const TOPIC := "sprite"
## The verbs that change nothing before their last wait: a request for one
## that Godot cancelled is asked again (`agent.gd`).
const ASK_AGAIN := ["read"]

const FbUtil := preload("util.gd")
const FbPaths := preload("paths.gd")
const FbPolicy := preload("policy.gd")
const FbScene := preload("scene_edit.gd")
const FbSheet := preload("sprite_sheet.gd")
const FbImport := preload("import.gd")

const ALIGNS := ["bottom", "center", "cell"]
const POCKETS := ["auto", "all", "none"]
## The most sheets one request reads.
const SHEETS_MOST := 16
## SpriteFrames' own frame rate and loop for a new animation.
const ENGINE_FPS := 5.0
const ENGINE_LOOP := true
## Texture filters by the names the Inspector gives them: a CanvasItem's own
## setting, and the project's default.
const NODE_FILTERS := {1: "Nearest", 2: "Linear", 3: "Nearest Mipmap", 4: "Linear Mipmap", 5: "Nearest Mipmap Anisotropic", 6: "Linear Mipmap Anisotropic"}
const PROJECT_FILTERS := {0: "Nearest", 1: "Linear", 2: "Linear Mipmap", 3: "Nearest Mipmap"}

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()

var _host: EditorPlugin


func _init(host: EditorPlugin) -> void:
	_host = host


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"read":
			return read(params)
		"import":
			return await import_sheets(params)
	return FbUtil.error("unknown_method", "The editor's sprite requests are read and import, not '%s'." % verb)


func read(params: Dictionary) -> Variant:
	var sheets: Variant = _sheets(params)
	if FbUtil.is_error(sheets):
		return sheets
	var panels: Array[Image] = []
	var answers := []
	for sheet: Dictionary in sheets:
		answers.append(_sheet_answer(sheet))
		panels.append(FbSheet.sheet_panel(sheet["image"], sheet["keyed"], sheet["cells"], sheet["first"]))
	return {"sheets": answers, "picture": _picture(FbSheet.squarest(panels))}


func import_sheets(params: Dictionary) -> Variant:
	var refused: Variant = policy.refuse_before_arrival()
	if refused != null:
		return refused
	var output: Variant = FbPaths.to_project_path(str(params.get("output", "")), PackedStringArray(["tres", "res"]))
	if FbUtil.is_error(output):
		return output
	var picture_path: String = (output as String).get_basename() + ".png"
	for path: String in [output, picture_path]:
		refused = policy.refuse_path(path)
		if refused != null:
			return refused
	var align := str(params.get("align", "bottom"))
	if not align in ALIGNS:
		return FbUtil.error("bad_request", "align is bottom, center or cell, not '%s'." % align)
	var height := int(params.get("frame_height", 0))
	if height < 0:
		return FbUtil.error("bad_request", "frame_height is a height in pixels.")
	var animations: Variant = _animations(params.get("animations"))
	if FbUtil.is_error(animations):
		return animations
	var sheets: Variant = _sheets(params)
	if FbUtil.is_error(sheets):
		return sheets
	for sheet: Dictionary in sheets:
		if sheet["res_path"] == picture_path:
			return FbUtil.error("bad_path", "The frames are written to %s, which is the sheet %s itself. Give output another name." % [picture_path, sheet["path"]])

	# Every cell of every sheet, numbered as read answers them.
	var numbered := []
	for s in (sheets as Array).size():
		for cell: Dictionary in sheets[s]["cells"]:
			numbered.append({"sheet": s, "rect": cell["rect"], "slot": cell["slot"], "pixels": cell["pixels"]})
	var picks := []
	var labels := []
	for animation: Dictionary in animations:
		var row_labels := []
		for frame: Array in animation["frames"]:
			var pick := []
			for number: int in frame:
				if number < 0 or number >= numbered.size():
					return FbUtil.error("bad_request", "%s names cell %d, and the sheets have cells 0 to %d. Read them with flockbay_sprite_sheet_read to see each cell's number." % [animation["name"], number, numbered.size() - 1])
				if numbered[number]["pixels"] == 0:
					return FbUtil.error("bad_request", "%s names cell %d, which is empty." % [animation["name"], number])
				pick.append(numbered[number])
			picks.append(pick)
			row_labels.append("+".join(PackedStringArray(frame.map(func(n: int) -> String: return str(n)))))
		labels.append(row_labels)
	var keyed: Array[Image] = []
	for sheet: Dictionary in sheets:
		keyed.append(sheet["keyed"])
	var built: Variant = FbSheet.frames(keyed, picks, align)
	if FbUtil.is_error(built):
		return built
	var images: Array[Image] = built["images"]
	var size: Vector2i = built["size"]
	var resampled := ""
	if height > 0 and height != size.y:
		var scaled := FbSheet.resized(images, size, height)
		images = scaled["images"]
		size = scaled["size"]
		resampled = scaled["how"]
	var rows := []
	var at := 0
	var most := 0
	for animation: Dictionary in animations:
		var count: int = (animation["frames"] as Array).size()
		rows.append(images.slice(at, at + count))
		at += count
		most = maxi(most, count)
	if most * size.x > FbSheet.TEXTURE_LONGEST or rows.size() * size.y > FbSheet.TEXTURE_LONGEST:
		return FbUtil.error("too_large", "The frames would make a %d x %d px texture, past Godot's %d px. Give frame_height, or split the animations over two calls with two outputs." % [most * size.x, rows.size() * size.y, FbSheet.TEXTURE_LONGEST])

	# The node, checked before anything is written.
	var target: Variant = null
	if str(params.get("node", "")) != "":
		target = _target(params)
		if FbUtil.is_error(target):
			return target

	# What is already at the output.
	var frames_res: SpriteFrames = null
	if FileAccess.file_exists(output):
		var existing := ResourceLoader.load(output)
		if not existing is SpriteFrames:
			return FbUtil.error("exists", "%s is a %s, not a SpriteFrames, so it was left as it is. Give output another path." % [output, existing.get_class() if existing != null else "file Godot cannot read"])
		frames_res = existing
	if FileAccess.file_exists(picture_path) and not bool(params.get("overwrite", false)) and not _uses(frames_res, picture_path):
		return FbUtil.error("exists", "%s already exists and %s does not use it, so nothing was written. Pass overwrite: true to replace it, or give output another name." % [picture_path, output])

	# The frames' picture, imported.
	var new_folder := FbPaths.ensure_parent_dir(picture_path)
	var written := FbSheet.layout(rows, size).save_png(ProjectSettings.globalize_path(picture_path))
	if written != OK:
		return FbUtil.error("write_failed", "Godot could not write %s (error %d). Nothing else was changed." % [picture_path, written])
	var importer: RefCounted = FbImport.new(_host)
	importer.policy = policy
	var imported: Variant = await importer.reimport({"paths": [picture_path]})
	if FbUtil.is_error(imported):
		return imported
	if not bool(imported.get("scan_landed", false)):
		return FbUtil.error("editor_importing", "The frames were written to %s, but the editor was still importing other files, so the SpriteFrames was not made. Ask again once it finishes." % picture_path)
	var texture := ResourceLoader.load(picture_path, "Texture2D") as Texture2D
	if texture == null:
		return FbUtil.error("import_failed", "The frames were written to %s, but Godot did not import it as a texture, so the SpriteFrames was not made. %s" % [picture_path, str(imported.get("errors", []))])

	# The SpriteFrames, replaced whole.
	var removed := _contents(frames_res)
	var fresh := frames_res == null
	if fresh:
		frames_res = SpriteFrames.new()
	for name in frames_res.get_animation_names():
		frames_res.remove_animation(name)
	var answers := []
	for r in (animations as Array).size():
		var animation: Dictionary = animations[r]
		var name := StringName(animation["name"])
		frames_res.add_animation(name)
		frames_res.set_animation_speed(name, animation["fps"])
		frames_res.set_animation_loop(name, animation["loop"])
		var indices := []
		for c in (animation["frames"] as Array).size():
			var region := AtlasTexture.new()
			region.atlas = texture
			region.region = Rect2(c * size.x, r * size.y, size.x, size.y)
			region.filter_clip = true
			frames_res.add_frame(name, region)
			indices.append(r * most + c)
		answers.append({"name": animation["name"], "frames": indices.size(), "fps": animation["fps"], "loop": animation["loop"], "cells": labels[r], "sheet_frames": indices})
	var saved := ResourceSaver.save(frames_res, output)
	if saved != OK:
		return FbUtil.error("save_failed", "The frames were written to %s, but Godot could not write %s (error %d)." % [picture_path, output, saved])
	if fresh:
		frames_res.take_over_path(output)
	if new_folder:
		FbUtil.scan_soon()
	else:
		EditorInterface.get_resource_filesystem().update_file(output)

	var answer := {
		"frames": output,
		"picture": picture_path,
		"frame_size": [size.x, size.y],
		"pivot": [(built["pivot"] as Vector2i).x, (built["pivot"] as Vector2i).y] if resampled == "" else null,
		"align": align,
		"resampled": resampled,
		"grid": [most, rows.size()],
		"animations": answers,
		"removed": removed["animations"],
		"sheets": (sheets as Array).map(_sheet_answer),
	}
	if target != null:
		answer["node"] = _give(params, target, frames_res, texture, removed, most, rows.size())
	var panels: Array[Image] = []
	for sheet: Dictionary in sheets:
		panels.append(FbSheet.sheet_panel(sheet["image"], null, sheet["cells"], sheet["first"]))
	var sides: Array[Image] = [FbSheet.squarest(panels), FbSheet.frames_panel(rows, labels, size)]
	answer["look"] = _picture(FbSheet.squarest(sides))
	return answer


## The sheets the request names, each read and keyed and its cells found:
## `[{path, res_path, image, keyed, background, cells, grid, leftover, stray,
## first}]`, `first` being the number of its first cell. Or a failure.
func _sheets(params: Dictionary) -> Variant:
	var given: Variant = params.get("sheets")
	if not given is Array or (given as Array).is_empty():
		return FbUtil.error("bad_request", "sheets is a list of sheets, such as [{\"path\": \"res://art/hero_walk.png\"}].")
	if (given as Array).size() > SHEETS_MOST:
		return FbUtil.error("bad_request", "One call reads at most %d sheets." % SHEETS_MOST)
	var pockets := str(params.get("pockets", "auto"))
	if not pockets in POCKETS:
		return FbUtil.error("bad_request", "pockets is auto, all or none, not '%s'." % pockets)
	var out := []
	var first := 0
	for entry: Variant in given:
		var path := ""
		var columns := 0
		var rows := 0
		if entry is String:
			path = entry
		elif entry is Dictionary:
			path = str(entry.get("path", ""))
			columns = int(entry.get("columns", 0))
			rows = int(entry.get("rows", 0))
		else:
			return FbUtil.error("bad_request", "Each sheet is {\"path\": …} with columns and rows when it is cut by an even grid.")
		if (columns > 0) != (rows > 0):
			return FbUtil.error("bad_request", "%s: give columns and rows together, or neither to find the cells from the art." % path)
		var loaded: Variant = FbSheet.load_sheet(path)
		if FbUtil.is_error(loaded):
			return loaded
		var image: Image = loaded
		if columns > image.get_width() or rows > image.get_height():
			return FbUtil.error("bad_request", "%s is %d x %d px, too small for %d columns and %d rows." % [path, image.get_width(), image.get_height(), columns, rows])
		var keyed := FbSheet.key(image, pockets)
		var found := FbSheet.cells(keyed["fg"], image.get_width(), image.get_height(), columns, rows)
		var res_path: Variant = FbPaths.to_project_path(path)
		out.append({
			"path": path,
			"res_path": res_path if not FbUtil.is_error(res_path) else "",
			"image": image,
			"keyed": keyed["keyed"],
			"background": keyed["background"],
			"cells": found["cells"],
			"grid": found["grid"],
			"leftover": found["leftover"],
			"stray": found["stray"],
			"first": first,
		})
		first += (found["cells"] as Array).size()
	return out


## The animations the request names, each `{name, frames: [[cell, …], …], fps,
## loop}`, or a failure. A frame is a cell's number, or a list of numbers that
## make one frame together.
func _animations(given: Variant) -> Variant:
	if not given is Array or (given as Array).is_empty():
		return FbUtil.error("bad_request", "animations is a list such as [{\"name\": \"walk_down\", \"frames\": [0, 1, 2, 3], \"fps\": 8}].")
	var out := []
	var names := {}
	for entry: Variant in given:
		if not entry is Dictionary:
			return FbUtil.error("bad_request", "Each animation is {\"name\", \"frames\", \"fps\", \"loop\"}.")
		var name := str(entry.get("name", "")).strip_edges()
		if name == "":
			return FbUtil.error("bad_request", "Each animation needs a name, such as walk_down.")
		if names.has(name):
			return FbUtil.error("bad_request", "Two animations are called %s." % name)
		names[name] = true
		var frames: Variant = entry.get("frames")
		if not frames is Array or (frames as Array).is_empty():
			return FbUtil.error("bad_request", "%s needs frames: the numbers of its cells in play order." % name)
		var listed := []
		for frame: Variant in frames:
			var numbers: Array = frame if frame is Array else [frame]
			var cells := []
			for number: Variant in numbers:
				if not (number is int or number is float) or float(number) != floorf(float(number)):
					return FbUtil.error("bad_request", "%s: a frame is a cell number, or a list of cell numbers that make one frame together, not %s." % [name, str(frame)])
				cells.append(int(number))
			if cells.is_empty():
				return FbUtil.error("bad_request", "%s has a frame with no cells." % name)
			listed.append(cells)
		var fps := float(entry.get("fps", ENGINE_FPS))
		if fps <= 0.0:
			return FbUtil.error("bad_request", "%s: fps is frames a second, more than 0." % name)
		out.append({"name": name, "frames": listed, "fps": fps, "loop": bool(entry.get("loop", ENGINE_LOOP))})
	return out


## The node to give the frames to, once it may be changed: `{root, node,
## kind}`, kind "frames" for a node with a SpriteFrames and "sheet" for a
## Sprite2D or Sprite3D. Or a failure.
func _target(params: Dictionary) -> Variant:
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	var refused: Variant = policy.refuse_scene(root)
	if refused != null:
		return refused
	var path := str(params.get("node", ""))
	var found: Variant = FbScene.find_node(root, path)
	if FbUtil.is_error(found):
		return found
	var node: Node = found
	if "sprite_frames" in node:
		return {"root": root, "node": node, "kind": "frames"}
	if "hframes" in node and "texture" in node:
		return {"root": root, "node": node, "kind": "sheet"}
	return FbUtil.error("bad_type", "%s is a %s. Give the AnimatedSprite2D, AnimatedSprite3D, Sprite2D or Sprite3D that draws the character." % [FbScene.display_path(root, node), node.get_class()])


## Points the node at the new frames as one undoable step and saves the scene.
func _give(params: Dictionary, target: Dictionary, frames_res: SpriteFrames, texture: Texture2D, removed: Dictionary, columns: int, rows: int) -> Dictionary:
	var root: Node = target["root"]
	var node: Node = target["node"]
	var told := {"path": FbScene.path_of(root, node), "type": node.get_class()}
	var ur = FbScene.changes_for(root)
	ur.create_action(FbScene.action(params, "Replace the frames of %s" % node.name), UndoRedo.MERGE_DISABLE, root)
	if target["kind"] == "frames":
		var old_frames: Variant = node.get("sprite_frames")
		var before := removed if old_frames == frames_res else _contents(old_frames)
		var names := frames_res.get_animation_names()
		var animation := StringName(node.get("animation"))
		var playing: StringName = animation if String(animation) in names else StringName(names[0])
		var autoplay := str(node.get("autoplay"))
		var autoplay_now := autoplay if autoplay == "" or autoplay in names else ""
		for change: Array in [["sprite_frames", frames_res], ["animation", playing], ["autoplay", autoplay_now], ["frame", 0], ["frame_progress", 0.0]]:
			ur.add_do_property(node, change[0], change[1])
			ur.add_undo_property(node, change[0], node.get(change[0]))
		told["animation"] = String(playing)
		told["autoplay_was"] = autoplay
		told["autoplay"] = autoplay_now
		told["old_animations"] = before["animations"]
		told["old_frame_size"] = before["frame_size"]
		if old_frames is SpriteFrames and old_frames != frames_res and (old_frames as SpriteFrames).resource_path.begins_with("res://") and not (old_frames as SpriteFrames).resource_path.contains("::"):
			told["old_file"] = (old_frames as SpriteFrames).resource_path
	else:
		var old_texture: Variant = node.get("texture")
		if old_texture is Texture2D:
			told["old_texture"] = (old_texture as Texture2D).resource_path
			told["old_frame_size"] = [(old_texture as Texture2D).get_width() / maxi(1, int(node.get("hframes"))), (old_texture as Texture2D).get_height() / maxi(1, int(node.get("vframes")))]
		for change: Array in [["texture", texture], ["hframes", columns], ["vframes", rows], ["frame", 0], ["region_enabled", false]]:
			ur.add_do_property(node, change[0], change[1])
			ur.add_undo_property(node, change[0], node.get(change[0]))
	ur.commit_action()
	told["saved"] = FbScene.save(root)
	if node is CanvasItem:
		told["filter"] = _filter(node as CanvasItem)
	return told


## The texture filter a CanvasItem draws with, by its Inspector name: its own,
## its nearest parent's that sets one, or the project's default.
func _filter(item: CanvasItem) -> String:
	var at: Node = item
	while at is CanvasItem:
		var own := (at as CanvasItem).texture_filter
		if own != CanvasItem.TEXTURE_FILTER_PARENT_NODE:
			return NODE_FILTERS.get(own, "Linear")
		at = at.get_parent()
	return PROJECT_FILTERS.get(int(ProjectSettings.get_setting("rendering/textures/canvas_textures/default_texture_filter", 1)), "Linear")


## A SpriteFrames' animations and the size of its first frame:
## `{animations: [{name, frames}], frame_size}`.
func _contents(frames_res: Variant) -> Dictionary:
	var listed := []
	var frame_size: Variant = null
	if frames_res is SpriteFrames:
		for name in (frames_res as SpriteFrames).get_animation_names():
			var count := (frames_res as SpriteFrames).get_frame_count(name)
			listed.append({"name": String(name), "frames": count})
			if frame_size == null and count > 0:
				var first := (frames_res as SpriteFrames).get_frame_texture(name, 0)
				if first != null:
					frame_size = [first.get_width(), first.get_height()]
	return {"animations": listed, "frame_size": frame_size}


## Whether the SpriteFrames draws from the picture at `path`.
func _uses(frames_res: SpriteFrames, path: String) -> bool:
	if frames_res == null:
		return false
	for name in frames_res.get_animation_names():
		for f in frames_res.get_frame_count(name):
			var texture := frames_res.get_frame_texture(name, f)
			if texture is AtlasTexture and (texture as AtlasTexture).atlas != null and (texture as AtlasTexture).atlas.resource_path == path:
				return true
	return false


## A sheet as the answer reports it.
func _sheet_answer(sheet: Dictionary) -> Dictionary:
	var image: Image = sheet["image"]
	var cells := []
	for k in (sheet["cells"] as Array).size():
		var cell: Dictionary = sheet["cells"][k]
		var rect: Rect2i = cell["rect"]
		cells.append({
			"number": int(sheet["first"]) + k,
			"row": cell["row"],
			"column": cell["column"],
			"x": rect.position.x, "y": rect.position.y, "width": rect.size.x, "height": rect.size.y,
			"pixels": cell["pixels"],
		})
	var leftover: Vector2i = sheet["leftover"]
	return {
		"path": sheet["path"],
		"width": image.get_width(),
		"height": image.get_height(),
		"background": sheet["background"],
		"cells": cells,
		"grid": sheet["grid"],
		"leftover": [leftover.x, leftover.y],
		"stray": sheet["stray"],
	}


func _picture(image: Image) -> Dictionary:
	return {
		"image": Marshalls.raw_to_base64(image.save_png_to_buffer()),
		"mime": "image/png",
		"width": image.get_width(),
		"height": image.get_height(),
	}
