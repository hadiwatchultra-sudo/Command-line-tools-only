@tool
extends RefCounted
## Adds, removes, renames, moves, duplicates, reads and changes nodes in the
## scene being edited: `editor.node.add`, `.delete`, `.rename`, `.move`,
## `.duplicate`, `.get` and `.set`. Each change is one action in the editor's
## undo history, named "Flockbay: <what>", and the scene is saved after it.
##
## A change to a scene that is Flockbay's own, or to the live world the editor
## mounts under the main scene, is refused in words before anything changes
## (`policy.gd`).

const TOPIC := "node"

const FbUtil := preload("util.gd")
const FbCodec := preload("codec.gd")
const FbScene := preload("scene_edit.gd")
const FbPolicy := preload("policy.gd")

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()


func _init(_host: EditorPlugin) -> void:
	pass


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"add":
			return add(params)
		"delete":
			return delete(params)
		"rename":
			return rename(params)
		"move":
			return move(params)
		"duplicate":
			return duplicate(params)
		"get":
			return get_node_info(params)
		"set":
			return set_properties(params)
	return FbUtil.error("unknown_method", "The editor has no node request called %s." % verb)


## The scene to change and the node at `path` in it, once both may be changed:
## `[root, node]` or a failure.
func _writable(params: Dictionary, path: String) -> Variant:
	var refused: Variant = policy.refuse_before_arrival()
	if refused != null:
		return refused
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	refused = policy.refuse_scene(root)
	if refused != null:
		return refused
	var found: Variant = _writable_node(root, path)
	if FbUtil.is_error(found):
		return found
	return [root, found]


## The node at `path` once it may be changed, or a failure.
func _writable_node(root: Node, path: String) -> Variant:
	return FbScene.find_node(root, path)


func add(params: Dictionary) -> Variant:
	var target: Variant = _writable(params, str(params.get("parent", ".")))
	if FbUtil.is_error(target):
		return target
	var root: Node = target[0]
	var parent: Node = target[1]

	var type := str(params.get("type", ""))
	var instance := str(params.get("instance", ""))
	var created: Variant
	if instance != "":
		created = FbScene.instantiate_scene(instance, root)
	elif type != "":
		created = FbScene.create_node(type)
	else:
		return FbUtil.error("bad_request", "Pass type (a node class such as Sprite2D) or instance (a scene file to place).")
	if FbUtil.is_error(created):
		return created
	var node: Node = created

	if params.has("name") and str(params["name"]) != "":
		node.name = str(params["name"]).validate_node_name()
	elif instance != "":
		node.name = FbScene.node_name_from_file(instance)

	if params.has("script") and str(params["script"]) != "":
		var script: Variant = _load_script_for(node, str(params["script"]))
		if FbUtil.is_error(script):
			node.free()
			return script
		node.set_script(script)

	var properties: Dictionary = params.get("properties", {}) if params.get("properties") is Dictionary else {}
	var converted: Variant = _convert_properties(node, properties, root)
	if FbUtil.is_error(converted):
		node.free()
		return converted

	var ur = FbScene.changes_for(root)
	ur.create_action(FbScene.action(params, "Add %s" % node.name), UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(parent, "add_child", node, true)
	if params.has("index"):
		ur.add_do_method(parent, "move_child", node, int(params["index"]))
	ur.add_do_method(node, "set_owner", root)
	for change in converted:
		ur.add_do_method(node, "set_indexed", NodePath(change[0]), change[1])
	ur.add_do_reference(node)
	ur.add_undo_method(parent, "remove_child", node)
	ur.commit_action()

	return {
		"path": FbScene.path_of(root, node),
		"type": FbCodec.type_name(node),
		"instance": node.scene_file_path,
		"notes": _read_back(node, converted),
		"saved": FbScene.save(root),
	}


func delete(params: Dictionary) -> Variant:
	var target: Variant = _writable(params, str(params.get("path", "")))
	if FbUtil.is_error(target):
		return target
	var root: Node = target[0]
	var node: Node = target[1]
	if node == root:
		return FbUtil.error("bad_request", "The root node cannot be deleted. Make a new scene with flockbay_scene_create instead.")
	var parent := node.get_parent()
	var path := FbScene.path_of(root, node)

	var ur = FbScene.changes_for(root)
	ur.create_action(FbScene.action(params, "Delete %s" % node.name), UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(parent, "remove_child", node)
	ur.add_undo_method(parent, "add_child", node, true)
	ur.add_undo_method(parent, "move_child", node, node.get_index())
	for owned in FbScene.owned_nodes(node, root):
		ur.add_undo_method(owned, "set_owner", root)
	ur.add_undo_reference(node)
	ur.commit_action()
	return {"deleted": path, "saved": FbScene.save(root)}


func rename(params: Dictionary) -> Variant:
	var target: Variant = _writable(params, str(params.get("path", "")))
	if FbUtil.is_error(target):
		return target
	var root: Node = target[0]
	var node: Node = target[1]
	var wanted := str(params.get("name", "")).strip_edges()
	var clean := wanted.validate_node_name()
	if clean == "":
		return FbUtil.error("bad_request", "Pass the new name.")
	var parent := node.get_parent()
	if parent != null and parent.has_node(NodePath(clean)) and parent.get_node(NodePath(clean)) != node:
		return FbUtil.error("name_taken", "'%s' already has a child named %s." % [FbScene.path_of(root, parent), clean])
	var old := str(node.name)

	var ur = FbScene.changes_for(root)
	ur.create_action(FbScene.action(params, "Rename %s to %s" % [old, clean]), UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(node, "set_name", clean)
	ur.add_undo_method(node, "set_name", old)
	ur.commit_action()
	var notes := PackedStringArray()
	if clean != wanted:
		notes.append("Node names cannot contain . : @ / \" %%, so the name became %s." % clean)
	return {"path": FbScene.path_of(root, node), "notes": notes, "saved": FbScene.save(root)}


## Keeps the node's place in the world by default: its global transform
## (Node2D, Node3D) or global position (Control) is put back after the move.
func move(params: Dictionary) -> Variant:
	var target: Variant = _writable(params, str(params.get("path", "")))
	if FbUtil.is_error(target):
		return target
	var root: Node = target[0]
	var node: Node = target[1]
	if node == root:
		return FbUtil.error("bad_request", "The root node cannot be moved.")
	var old_parent := node.get_parent()
	var new_parent: Node = old_parent
	if params.has("parent"):
		var destination: Variant = _writable_node(root, str(params["parent"]))
		if FbUtil.is_error(destination):
			return destination
		new_parent = destination
	if new_parent == node or node.is_ancestor_of(new_parent):
		return FbUtil.error("bad_request", "A node cannot be moved inside itself.")
	var old_index := node.get_index()
	var new_index := int(params.get("index", -1))
	var keep_global := bool(params.get("keep_global_transform", true))

	var ur = FbScene.changes_for(root)
	ur.create_action(FbScene.action(params, "Move %s" % node.name), UndoRedo.MERGE_DISABLE, root)
	if new_parent == old_parent:
		var target_index := new_index if new_index >= 0 else old_parent.get_child_count() - 1
		ur.add_do_method(old_parent, "move_child", node, target_index)
		ur.add_undo_method(old_parent, "move_child", node, old_index)
	else:
		var owned := FbScene.owned_nodes(node, root)
		ur.add_do_method(self, "_reparent", node, new_parent, new_index, keep_global, root, owned)
		ur.add_undo_method(self, "_reparent", node, old_parent, old_index, keep_global, root, owned)
	ur.commit_action()
	return {"path": FbScene.path_of(root, node), "index": node.get_index(), "saved": FbScene.save(root)}


func _reparent(node: Node, parent: Node, index: int, keep_global: bool, root: Node, owned: Array[Node]) -> void:
	var saved: Variant = null
	if keep_global:
		if node is Node2D:
			saved = (node as Node2D).global_transform
		elif node is Node3D:
			saved = (node as Node3D).global_transform
		elif node is Control:
			saved = (node as Control).global_position
	node.get_parent().remove_child(node)
	parent.add_child(node, true)
	if index >= 0:
		parent.move_child(node, index)
	for owned_node in owned:
		owned_node.owner = root
	if saved != null:
		if node is Node2D:
			(node as Node2D).global_transform = saved
		elif node is Node3D:
			(node as Node3D).global_transform = saved
		elif node is Control:
			(node as Control).global_position = saved


func duplicate(params: Dictionary) -> Variant:
	var target: Variant = _writable(params, str(params.get("path", "")))
	if FbUtil.is_error(target):
		return target
	var root: Node = target[0]
	var node: Node = target[1]
	if node == root:
		return FbUtil.error("bad_request", "The root node cannot be duplicated. Instance the scene instead.")
	var parent := node.get_parent()
	if params.has("parent"):
		var destination: Variant = _writable_node(root, str(params["parent"]))
		if FbUtil.is_error(destination):
			return destination
		parent = destination

	var copy := node.duplicate()
	if params.has("name") and str(params["name"]) != "":
		copy.name = str(params["name"]).validate_node_name()
	var to_own: Array[Node] = []
	for original in FbScene.owned_nodes(node, root):
		var relative := node.get_path_to(original)
		var twin := copy if original == node else copy.get_node_or_null(relative)
		if twin != null:
			to_own.append(twin)

	var ur = FbScene.changes_for(root)
	ur.create_action(FbScene.action(params, "Duplicate %s" % node.name), UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(parent, "add_child", copy, true)
	if parent == node.get_parent():
		ur.add_do_method(parent, "move_child", copy, node.get_index() + 1)
	for twin in to_own:
		ur.add_do_method(twin, "set_owner", root)
	ur.add_do_reference(copy)
	ur.add_undo_method(parent, "remove_child", copy)
	ur.commit_action()
	return {"path": FbScene.path_of(root, copy), "saved": FbScene.save(root)}


func get_node_info(params: Dictionary) -> Variant:
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	var found: Variant = FbScene.find_node(root, str(params.get("path", ".")), true)
	if FbUtil.is_error(found):
		return found
	var node: Node = found
	var script: Script = node.get_script()
	var children := PackedStringArray()
	for child in node.get_children():
		children.append(str(child.name))
	var groups := PackedStringArray()
	for group in node.get_groups():
		if not str(group).begins_with("_"):
			groups.append(str(group))

	var info := {
		"path": FbScene.path_of(root, node),
		"type": FbCodec.type_name(node),
		"engine_class": node.get_class(),
		"script": script.resource_path if script != null else "",
		"instance": node.scene_file_path if node != root else "",
		"groups": groups,
		"children": children,
		"editable": FbScene.is_editable(root, node),
	}

	var requested: Variant = params.get("properties")
	if requested is Array and not requested.is_empty():
		var values := {}
		for name in requested:
			var resolved: Variant = FbCodec.resolve_property(node, str(name))
			if FbUtil.is_error(resolved):
				return resolved
			values[str(name)] = {
				"type": _type_label(resolved["info"]),
				"value": FbCodec.property_to_json(node.get_indexed(FbCodec.property_path(str(name))), resolved["info"], root),
			}
		info["properties"] = values
		return info

	# With no property named, every value is shown short, as the scene tree
	# shows it; `shortened` counts those that were and names the first.
	var shortened := {}
	if bool(params.get("all", false)):
		var every := {}
		for property in node.get_property_list():
			var usage: int = property["usage"]
			if not (usage & PROPERTY_USAGE_EDITOR) or usage & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_SUBGROUP):
				continue
			var name := str(property["name"])
			every[name] = {"type": _type_label(property), "value": _shown(FbCodec.brief(node.get(name), property, root), name, shortened)}
		info["properties"] = every
	else:
		var changed := {}
		for entry in FbCodec.changed_entries(node):
			changed[entry[0]] = _shown(FbCodec.brief(entry[1], entry[2], root), entry[0], shortened)
		info["changed"] = changed
		if script != null:
			var variables := {}
			for property in script.get_script_property_list():
				if int(property["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
					var name := str(property["name"])
					variables[name] = {"type": _type_label(property), "value": _shown(FbCodec.brief(node.get(name), property, root), name, shortened)}
			info["script_variables"] = variables
	if not shortened.is_empty():
		info["shortened"] = shortened
	return info


## A value Codec.brief showed, counted in `shortened` ({count, property}: how
## many were shown short and the first of them) when it was.
static func _shown(brief: Array, name: String, shortened: Dictionary) -> Variant:
	if brief[1]:
		if shortened.is_empty():
			shortened["count"] = 0
			shortened["property"] = name
		shortened["count"] = int(shortened["count"]) + 1
	return brief[0]


## All or nothing: every value is converted before anything changes.
func set_properties(params: Dictionary) -> Variant:
	var target: Variant = _writable(params, str(params.get("path", ".")))
	if FbUtil.is_error(target):
		return target
	var root: Node = target[0]
	var node: Node = target[1]
	var properties: Variant = params.get("properties", {})
	if not properties is Dictionary or properties.is_empty():
		return FbUtil.error("bad_request", "Pass properties: an object of property names and values.")

	var converted: Variant = _convert_properties(node, properties, root)
	if FbUtil.is_error(converted):
		return converted

	var names := PackedStringArray()
	for change in converted:
		names.append(change[0])
	var ur = FbScene.changes_for(root)
	ur.create_action(FbScene.action(params, "Set %s on %s" % [", ".join(names), node.name]), UndoRedo.MERGE_DISABLE, root)
	for change in converted:
		var name: String = change[0]
		var old: Variant = node.get_indexed(NodePath(name))
		if name.contains(":"):
			ur.add_do_method(node, "set_indexed", NodePath(name), change[1])
			ur.add_undo_method(node, "set_indexed", NodePath(name), old)
		else:
			ur.add_do_property(node, name, change[1])
			ur.add_undo_property(node, name, old)
	ur.commit_action()

	var values := {}
	for change in converted:
		values[change[0]] = FbCodec.property_to_json(node.get_indexed(NodePath(change[0])), change[2], root)
	return {
		"path": FbScene.path_of(root, node),
		"values": values,
		"notes": _read_back(node, converted),
		"saved": FbScene.save(root),
	}


## Converts every requested property before anything changes, so a bad value
## leaves the scene untouched. `[[name, value, info], …]` or a failure.
func _convert_properties(node: Node, properties: Dictionary, root: Node) -> Variant:
	var out := []
	var problems := PackedStringArray()
	for key in properties:
		var name := str(key)
		if name == "script":
			var script: Variant = null
			if properties[key] != null and str(properties[key]) != "":
				script = _load_script_for(node, str(properties[key]))
			if FbUtil.is_error(script):
				problems.append(FbUtil.error_body(script)["message"])
			else:
				out.append([name, script, {"name": "script", "type": TYPE_OBJECT}])
			continue
		var resolved: Variant = FbCodec.resolve_property(node, name)
		if FbUtil.is_error(resolved):
			problems.append(FbUtil.error_body(resolved)["message"])
			continue
		var value: Variant = FbCodec.from_json(properties[key], resolved["info"], root)
		if FbUtil.is_error(value):
			problems.append(FbUtil.error_body(value)["message"])
			continue
		out.append([name, value, resolved["info"]])
	if not problems.is_empty():
		return FbUtil.error("bad_value", "Nothing was changed.\n" + "\n".join(problems))
	return out


func _load_script_for(node: Node, path: String) -> Variant:
	var loaded: Variant = FbCodec.load_resource(path, PackedStringArray(["Script"]), "script")
	if FbUtil.is_error(loaded):
		return loaded
	var script: Script = loaded
	if script is GDScript:
		FbScene.sync_script_from_disk(script, script.resource_path)
	var base := str(script.get_instance_base_type())
	if base != "" and not node.is_class(base):
		return FbUtil.error("bad_value", "%s extends %s, so it cannot go on a %s." % [script.resource_path, base, node.get_class()])
	return script


## Sentences for values Godot did not keep as given (clamped, snapped or refused).
func _read_back(node: Node, converted: Array) -> PackedStringArray:
	var notes := PackedStringArray()
	for change in converted:
		var now: Variant = node.get_indexed(NodePath(change[0]))
		var wanted: Variant = change[1]
		if typeof(now) == TYPE_OBJECT or typeof(wanted) == TYPE_OBJECT:
			if now != wanted:
				notes.append("%s did not take the new value." % change[0])
		elif not FbCodec.same(now, wanted) and not (typeof(now) == typeof(wanted) and var_to_str(now) == var_to_str(wanted)):
			notes.append("Godot kept %s for %s (asked for %s)." % [var_to_str(now), change[0], var_to_str(wanted)])
	return notes


func _type_label(info: Dictionary) -> String:
	var type: int = info.get("type", TYPE_NIL)
	if type == TYPE_OBJECT:
		var hint_string := str(info.get("hint_string", ""))
		if hint_string != "" and int(info.get("hint", 0)) in [PROPERTY_HINT_RESOURCE_TYPE, PROPERTY_HINT_NODE_TYPE]:
			return hint_string
		return str(info.get("class_name", "Object"))
	if type == TYPE_NIL:
		return "Variant"
	if int(info.get("hint", 0)) == PROPERTY_HINT_ENUM:
		return "enum(%s)" % str(info.get("hint_string", ""))
	return type_string(type)
