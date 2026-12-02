@tool
extends RefCounted
## What an agent may not change through the editor, as the app says it once
## the editor is on its line: `{"agentPolicy": {"ownedRoots": [{"path",
## "why"}, …]}}`, each path relative to the project (a folder or one file).
## The one list lives in the app; nothing here names a project path.
##
## A write to a scene under one of those roots, and opening one as the scene
## being edited (Play saves an open scene the editor thinks changed), is
## refused in words that say whose it is and where it is changed instead. Until the list has arrived, every write and
## every such open is refused in words: nothing is allowed on a guess.

const FbUtil := preload("util.gd")

const WHERE_INSTEAD := "Change project settings with flockbay_set_project_settings."

## `[{path, why}]`, paths without `res://` and without a trailing slash.
var _roots: Array[Dictionary] = []
var _arrived := false


## The app's `agentPolicy` body. A body without a list leaves writes refused.
func receive(body: Dictionary) -> void:
	var listed: Variant = body.get("ownedRoots")
	if not listed is Array:
		return
	var roots: Array[Dictionary] = []
	for entry in listed:
		if not entry is Dictionary:
			continue
		var path := str(entry.get("path", "")).strip_edges().replace("\\", "/").trim_prefix("res://").trim_suffix("/")
		if path.is_empty():
			continue
		roots.append({"path": path, "why": str(entry.get("why", "the app writes it"))})
	_roots = roots
	_arrived = true


func arrived() -> bool:
	return _arrived


## A failure when nothing may be written until the app has said what is its
## own, else null.
func refuse_before_arrival() -> Variant:
	if _arrived:
		return null
	return FbUtil.error("flockbay_policy_missing",
		"The app has not yet said which files in this game are Flockbay's own, so nothing was changed. Try again in a moment; if this keeps happening, reopen the game.")


## A failure when `res_path` (a res:// path) is Flockbay's own, or when the
## list has not arrived; else null.
func refuse_path(res_path: String) -> Variant:
	var early: Variant = refuse_before_arrival()
	if early != null:
		return early
	var relative := res_path.trim_prefix("res://").trim_suffix("/")
	var owner_root := {}
	for root: Dictionary in _roots:
		var path: String = root["path"]
		if relative == path or relative.begins_with(path + "/"):
			if owner_root.is_empty() or path.length() > str(owner_root["path"]).length():
				owner_root = root
	if owner_root.is_empty():
		return null
	return owned("res://" + relative, str(owner_root["why"]))


## A failure when the scene `root` is saved under a path that is Flockbay's
## own, or when the list has not arrived; else null. A scene never saved is
## the creator's.
func refuse_scene(root: Node) -> Variant:
	if root.scene_file_path.is_empty():
		return refuse_before_arrival()
	return refuse_path(root.scene_file_path)


static func owned(what: String, why: String) -> Dictionary:
	return FbUtil.error("owned_by_flockbay", "%s is Flockbay's own (%s). %s" % [what, why, WHERE_INSTEAD])
