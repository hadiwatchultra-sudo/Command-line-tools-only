@tool
extends RefCounted
## Creates, reads and changes resource files (.tres, .res), and reads
## resources stored inside a scene: `editor.resource.create`, `.read` and
## `.set`. A change to a file is one action in the editor's undo history,
## named "Flockbay: <what>", and the file is saved on every step of it, so
## Ctrl+Z puts the file back as well as the editor.
##
## A new resource is of an engine class a game can use, or of a class_name
## the project declares; never one of the editor's own. A file under a root
## that is Flockbay's own is read-only to an agent: a create or a change there
## is refused in words before anything is written (`policy.gd`).

const TOPIC := "resource"

const FbUtil := preload("util.gd")
const FbCompat := preload("../editor_compat.gd")
const FbPaths := preload("paths.gd")
const FbCodec := preload("codec.gd")
const FbScene := preload("scene_edit.gd")
const FbPolicy := preload("policy.gd")

const RESOURCE_EXTENSIONS := ["tres", "res"]

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()

## What the last save made by a step of this set's undo history returned.
var _last_save := OK


func _init(_host: EditorPlugin) -> void:
	pass


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"create":
			return create(params)
		"read":
			return read(params)
		"set":
			return set_properties(params)
	return FbUtil.error("unknown_method", "The editor has no resource request called %s." % verb)


func create(params: Dictionary) -> Variant:
	var path: Variant = FbPaths.to_project_path(str(params.get("path", "")), PackedStringArray(RESOURCE_EXTENSIONS))
	if FbUtil.is_error(path):
		return path
	var refused: Variant = policy.refuse_path(path)
	if refused != null:
		return refused
	if FileAccess.file_exists(path) and not bool(params.get("overwrite", false)):
		return FbUtil.error("exists", "%s already exists. Change it with flockbay_resource_set, or pass overwrite: true to replace it." % path)
	var properties: Variant = params.get("properties", {})
	if not properties is Dictionary:
		return FbUtil.error("bad_request", "properties must be an object.")
	var type := str(params.get("type", "")).strip_edges()
	var created: Variant = FbCodec.new_resource(type, properties, PackedStringArray(), null, "type")
	if FbUtil.is_error(created):
		return created
	var resource: Resource = created
	var engine_class := resource.get_class()
	if FbCompat.is_editor_class(engine_class):
		if type == engine_class:
			return FbUtil.error("bad_type", "%s is part of the Godot editor, not a resource a game can use." % type)
		return FbUtil.error("bad_type", "%s extends %s, part of the Godot editor, not a resource a game can use." % [type, engine_class])
	var new_folder := FbPaths.ensure_parent_dir(path)
	var err := ResourceSaver.save(resource, path)
	if err != OK:
		return FbUtil.error("save_failed", "Godot could not write %s (error %d)." % [path, err])
	resource.take_over_path(path)
	if new_folder:
		FbUtil.scan_soon()
	else:
		EditorInterface.get_resource_filesystem().update_file(path)
	return {"path": path, "type": FbCodec.type_name(resource), "properties": FbCodec.changed_properties(resource)}


func read(params: Dictionary) -> Variant:
	var resource: Variant = _target(params)
	if FbUtil.is_error(resource):
		return resource
	var res: Resource = resource
	return {
		"path": res.resource_path if FbCodec.is_file_resource(res) else "",
		"type": FbCodec.type_name(res),
		"properties": FbCodec.changed_properties(res),
	}


## All or nothing: every value is converted before anything changes.
func set_properties(params: Dictionary) -> Variant:
	var path: Variant = FbPaths.to_project_path(str(params.get("path", "")), PackedStringArray(RESOURCE_EXTENSIONS))
	if FbUtil.is_error(path):
		return path
	var refused: Variant = policy.refuse_path(path)
	if refused != null:
		return refused
	var loaded: Variant = FbCodec.load_resource(path, PackedStringArray(), "path")
	if FbUtil.is_error(loaded):
		return loaded
	var resource: Resource = loaded
	var properties: Variant = params.get("properties", {})
	if not properties is Dictionary or properties.is_empty():
		return FbUtil.error("bad_request", "Pass properties: an object of property names and values.")

	var changes := []
	var problems := PackedStringArray()
	for key in properties:
		var resolved: Variant = FbCodec.resolve_property(resource, str(key))
		if FbUtil.is_error(resolved):
			problems.append(FbUtil.error_body(resolved)["message"])
			continue
		var value: Variant = FbCodec.from_json(properties[key], resolved["info"])
		if FbUtil.is_error(value):
			problems.append(FbUtil.error_body(value)["message"])
			continue
		changes.append([str(key), value, resource.get_indexed(NodePath(str(key)))])
	if not problems.is_empty():
		return FbUtil.error("bad_value", "Nothing was changed.\n" + "\n".join(problems))

	# Godot 4.7.2 files a change to a resource saved in its own file under the
	# editor's global history rather than a scene's, which Ctrl+Z and
	# flockbay_undo both reach whichever scene is open.
	var ur := FbScene.undo_redo()
	FbCompat.create_action(ur, FbScene.action(params, "Change %s" % path.get_file()), UndoRedo.MERGE_DISABLE, null, false, false)
	for change in changes:
		ur.add_do_method(resource, "set_indexed", NodePath(change[0]), change[1])
		ur.add_undo_method(resource, "set_indexed", NodePath(change[0]), change[2])
	ur.add_do_method(self, "_save", resource, path)
	ur.add_undo_method(self, "_save", resource, path)
	ur.commit_action()
	var saved: String = "Saved %s." % path if _last_save == OK else "Saving %s failed (error %d), so the change is only in the editor." % [path, _last_save]
	return {"path": path, "type": FbCodec.type_name(resource), "properties": FbCodec.changed_properties(resource), "saved": saved}


func _save(resource: Resource, path: String) -> void:
	_last_save = ResourceSaver.save(resource, path)
	if _last_save != OK:
		push_error("Flockbay could not save %s (error %d)." % [path, _last_save])
	EditorInterface.get_resource_filesystem().update_file(path)


## The resource a read names: a file (path), or a property of a node in the
## scene being edited (node + property). A Resource or a failure.
func _target(params: Dictionary) -> Variant:
	if str(params.get("path", "")) != "":
		return FbCodec.load_resource(str(params["path"]), PackedStringArray(["Resource"]), "path")
	if str(params.get("node", "")) == "" or str(params.get("property", "")) == "":
		return FbUtil.error("bad_request", "Pass path (a resource file), or node and property (a resource stored in the scene).")
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	var found: Variant = FbScene.find_node(root, str(params["node"]), true)
	if FbUtil.is_error(found):
		return found
	var resolved: Variant = FbCodec.resolve_property(found, str(params["property"]))
	if FbUtil.is_error(resolved):
		return resolved
	var value: Variant = (found as Node).get_indexed(NodePath(str(params["property"])))
	if not value is Resource:
		return FbUtil.error("not_found", "%s on %s holds no resource." % [params["property"], params["node"]])
	return value
