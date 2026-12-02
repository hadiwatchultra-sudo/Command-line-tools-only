@tool
extends RefCounted
## Opens, creates, saves and reads scenes in the open editor:
## `editor.scene.open`, `.create`, `.save` and `.tree`, and `.current`: the
## scene being edited, which a node write that names no scene writes.
##
## The editor never writes the project settings: a new scene is never made
## the main scene here.

const TOPIC := "scene"

const FbUtil := preload("util.gd")
const FbPaths := preload("paths.gd")
const FbCodec := preload("codec.gd")
const FbScene := preload("scene_edit.gd")
const FbPolicy := preload("policy.gd")

const TREE_PROPERTY_LIMIT := 6

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()


func _init(_host: EditorPlugin) -> void:
	pass


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"open":
			return open(params)
		"create":
			return create(params)
		"save":
			return save(params)
		"tree":
			return tree(params)
		"current":
			return current()
	return FbUtil.error("unknown_method", "The editor has no scene request called %s." % verb)


## The res:// path of the scene being edited, "" when none is open or it was
## never saved.
func current() -> Variant:
	var root := EditorInterface.get_edited_scene_root()
	return {"scene": root.scene_file_path if root != null else ""}


func open(params: Dictionary) -> Variant:
	if str(params.get("scene", "")) == "":
		return FbUtil.error("bad_request", "Pass scene: the res:// path of a .tscn file.")
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	return {"scene": root.scene_file_path, "root": str(root.name), "type": FbCodec.type_name(root)}


func create(params: Dictionary) -> Variant:
	var path: Variant = FbPaths.to_project_path(str(params.get("path", "")), PackedStringArray(["tscn"]))
	if FbUtil.is_error(path):
		return path
	var refused: Variant = policy.refuse_path(path)
	if refused != null:
		return refused
	if FileAccess.file_exists(path):
		return FbUtil.error("exists", "%s already exists. Open it with flockbay_scene_open." % path)
	var created: Variant = FbScene.create_node(str(params.get("root_type", "Node")))
	if FbUtil.is_error(created):
		return created
	var root: Node = created
	var root_name := str(params.get("root_name", ""))
	root.name = root_name.validate_node_name() if root_name != "" else FbScene.node_name_from_file(path)

	var packed := PackedScene.new()
	var err := packed.pack(root)
	root.free()
	if err != OK:
		return FbUtil.error("save_failed", "Godot could not pack the new scene (error %d)." % err)
	var new_folder := FbPaths.ensure_parent_dir(path)
	err = ResourceSaver.save(packed, path)
	if err != OK:
		return FbUtil.error("save_failed", "Godot could not write %s (error %d)." % [path, err])
	if new_folder:
		FbUtil.scan_soon()
	else:
		EditorInterface.get_resource_filesystem().update_file(path)

	# Other agents at work: the editor stays on the scene the creator has open.
	if bool(params.get("keep_open_scene", false)):
		return {"scene": path, "root": str(root.name), "opened": false, "note": "Not opened in the editor, which stays on the scene the creator has open while other agents work: name this scene (scene: %s) in each change to it." % path}
	EditorInterface.open_scene_from_path(path)
	var opened := EditorInterface.get_edited_scene_root()
	var result := {"scene": path, "root": str(opened.name) if opened != null else "", "opened": opened != null and opened.scene_file_path == path}
	if str(ProjectSettings.get_setting("application/run/main_scene", "")) == "":
		result["note"] = "The project has no main scene yet. Set application/run/main_scene with flockbay_set_project_settings to make this the scene that runs."
	return result


func save(params: Dictionary) -> Variant:
	var root: Variant = FbScene.edited_root({"scene": params.get("scene", ""), "keep_open_scene": params.get("keep_open_scene", false)}, policy)
	if FbUtil.is_error(root):
		return root
	var target := str(params.get("path", ""))
	# A scene worked on from its file is already saved there; a path saves a
	# copy of it.
	if FbScene.is_off_screen(root):
		return _save_off_screen_copy(root, target, policy)
	if target != "":
		var path: Variant = FbPaths.to_project_path(target, PackedStringArray(["tscn", "scn"]))
		if FbUtil.is_error(path):
			return path
		var refused: Variant = policy.refuse_path(path)
		if refused != null:
			return refused
		FbPaths.ensure_parent_dir(path)
		EditorInterface.save_scene_as(path, DisplayServer.get_name() != "headless")
		var saved_root := EditorInterface.get_edited_scene_root()
		if saved_root == null or saved_root.scene_file_path != path or not FileAccess.file_exists(path):
			return FbUtil.error("save_failed", "Godot did not save the scene as %s. The editor's log says why." % path)
		return {"saved": path}
	if root.scene_file_path == "":
		return FbUtil.error("bad_request", "This scene has never been saved. Pass path, such as res://scenes/level.tscn.")
	var refused_here: Variant = policy.refuse_scene(root)
	if refused_here != null:
		return refused_here
	var err := FbScene.save_edited_scene()
	if err != OK:
		return FbUtil.error("save_failed", "Saving %s failed (error %d)." % [root.scene_file_path, err])
	return {"saved": root.scene_file_path}


func _save_off_screen_copy(root: Node, target: String, policy_here: RefCounted) -> Variant:
	if target == "":
		return {"saved": root.scene_file_path}
	var path: Variant = FbPaths.to_project_path(target, PackedStringArray(["tscn", "scn"]))
	if FbUtil.is_error(path):
		return path
	var refused: Variant = policy_here.refuse_path(path)
	if refused != null:
		return refused
	var packed := PackedScene.new()
	var err := packed.pack(root)
	if err != OK:
		return FbUtil.error("save_failed", "Godot could not pack %s (error %d)." % [root.scene_file_path, err])
	var new_folder := FbPaths.ensure_parent_dir(path)
	err = ResourceSaver.save(packed, path)
	if err != OK:
		return FbUtil.error("save_failed", "Godot could not write %s (error %d)." % [path, err])
	if new_folder:
		FbUtil.scan_soon()
	else:
		EditorInterface.get_resource_filesystem().update_file(path)
	return {"saved": path}


func tree(params: Dictionary) -> Variant:
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	var start: Variant = FbScene.find_node(root, str(params.get("node", ".")), true)
	if FbUtil.is_error(start):
		return start
	var max_depth := int(params.get("depth", 8))
	var max_nodes := int(params.get("max_nodes", 300))
	var nodes := []
	var state := {"truncated": 0, "shortened": {}}
	_walk(root, start, 0, max_depth, max_nodes, nodes, state)
	var result := {
		"scene": root.scene_file_path,
		"root": str(root.name),
		"nodes": nodes,
		"truncated": state["truncated"],
	}
	if not (state["shortened"] as Dictionary).is_empty():
		result["shortened"] = state["shortened"]
	return result


func _walk(root: Node, node: Node, depth: int, max_depth: int, max_nodes: int, out: Array, state: Dictionary) -> void:
	if out.size() >= max_nodes:
		state["truncated"] += 1
		return
	var entry := {
		"path": FbScene.path_of(root, node),
		"depth": depth,
		"type": FbCodec.type_name(node),
	}
	var script: Script = node.get_script()
	if script != null and script.resource_path != "":
		entry["script"] = script.resource_path
	var is_instance := node != root and node.scene_file_path != ""
	if is_instance:
		entry["instance"] = node.scene_file_path
	var properties := _key_properties(node, root, state["shortened"], entry["path"])
	if not properties.is_empty():
		entry["properties"] = properties
	var visible_children: Array[Node] = []
	for child in node.get_children():
		if FbScene.is_editable(root, child):
			visible_children.append(child)
	if depth >= max_depth and not visible_children.is_empty():
		entry["hidden_children"] = visible_children.size()
		out.append(entry)
		return
	out.append(entry)
	for child in visible_children:
		_walk(root, child, depth + 1, max_depth, max_nodes, out, state)


## The first properties that differ from their defaults, each as Codec.brief
## shows it. `shortened` counts the values shown short and names the first
## of them, with the node it is on, which flockbay_node_get naming it returns
## whole.
func _key_properties(node: Node, root: Node, shortened: Dictionary, path: String) -> Dictionary:
	var changed := FbCodec.changed_entries(node)
	var out := {}
	for entry in changed:
		if out.size() >= TREE_PROPERTY_LIMIT:
			out["…"] = "%d more; see flockbay_node_get" % (changed.size() - TREE_PROPERTY_LIMIT)
			break
		var shown: Array = FbCodec.brief(entry[1], entry[2], root)
		out[entry[0]] = shown[0]
		if shown[1]:
			if shortened.is_empty():
				shortened["count"] = 0
				shortened["node"] = path
				shortened["property"] = entry[0]
			shortened["count"] = int(shortened["count"]) + 1
	return out
