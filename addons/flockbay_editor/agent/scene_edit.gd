@tool
extends RefCounted
## What the scene and node requests share for reading or changing the scene
## being edited.
##
## Every change goes through the editor's undo history as one action named
## for who made it (`action_prefix`): "Flockbay: Add Player" for the turn's
## own AI, "Flockbay (Playtester): Add Enemy" for one of its subagents, "Your
## agent (MCP): Add Enemy" for an agent the developer runs over MCP. So the
## developer sees it happen and who made it, and Ctrl+Z steps back through it.
## After a change the scene is saved, because Play runs the game from its
## files.
##
## While more than one agent works on the game, the app says so in each
## request (`keep_open_scene`): a scene other than the one open in the editor
## is then worked on from its saved file and saved there, so the editor stays
## on the scene the creator has open and no agent's change lands in a scene
## another agent switched to.

const FbUtil := preload("util.gd")
const FbPaths := preload("paths.gd")
const FbCodec := preload("codec.gd")
const FbOffScreenChanges := preload("off_screen_changes.gd")
const FbCompat := preload("../editor_compat.gd")
const FB_TEXT := preload("../text.gd")

## What a change is called in the editor's undo history when its request
## names no agent, or names the turn's own AI.
const ACTION_PREFIX := FB_TEXT.HISTORY_FLOCKBAY
## The names the app gives in a request's `agent` (director/agent_leases.rs
## `agent_change_label`): the turn's own AI and an agent over MCP, each made
## unique among the agents at work with a number ("main agent 2"). Any other
## name is a subagent's role ("Playtester").
const TURN_AGENT := "main agent"
const MCP_AGENT := "MCP agent"


## The name of a change made for `params`: who made it, then what it was.
static func action(params: Dictionary, what: String) -> String:
	return action_prefix(params) + what


## What every change made for `params`' agent starts with, unique among the
## agents at work so an agent's Undo takes back only its own: "Flockbay: ",
## "Flockbay 2: " for a second turn's AI, "Flockbay (Playtester): ", "Your
## agent (MCP): ", "Your agent 2 (MCP): ".
static func action_prefix(params: Dictionary) -> String:
	var agent := str(params.get("agent", "")).strip_edges()
	if agent == "" or agent == TURN_AGENT:
		return ACTION_PREFIX
	var number := ""
	for base: String in [TURN_AGENT, MCP_AGENT]:
		if agent.begins_with(base + " ") and agent.trim_prefix(base + " ").is_valid_int():
			number = agent.trim_prefix(base + " ")
			agent = base
	if agent == TURN_AGENT:
		return ACTION_PREFIX if number == "" else FB_TEXT.HISTORY_FLOCKBAY_NUMBERED.format({"number": number})
	if agent == MCP_AGENT:
		return FB_TEXT.HISTORY_MCP if number == "" else FB_TEXT.HISTORY_MCP_NUMBERED.format({"number": number})
	return FB_TEXT.HISTORY_SUBAGENT.format({"role": agent})


## Scenes worked on from their saved file, by their root's instance id, with
## the path each is saved to. Each root is freed at the end of the frame it
## was read in.
static var _off_screen := {}


static func undo_redo() -> EditorUndoRedoManager:
	return FbCompat.undo_redo()


## Where a change to `root` is made: the editor's undo history for a scene
## open in the editor, or at once for one worked on from its file.
static func changes_for(root: Node) -> Variant:
	if is_off_screen(root):
		return FbOffScreenChanges.new()
	return FbCompat.undo_redo()


## Whether `root` is a scene worked on from its saved file.
static func is_off_screen(root: Node) -> bool:
	return _off_screen.has(root.get_instance_id())


## A scene read from its saved file, to change and save there.
static func _off_screen_root(path: String) -> Variant:
	for id in _off_screen.keys():
		if not is_instance_id_valid(id):
			_off_screen.erase(id)
	var packed := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var root: Node = packed.instantiate(PackedScene.GEN_EDIT_STATE_MAIN) if packed != null else null
	if root == null:
		return FbUtil.error("open_failed", "Godot could not read %s. %s" % [path, why_unloadable(path)])
	root.scene_file_path = path
	_off_screen[root.get_instance_id()] = path
	root.queue_free()
	return root


## The root of the scene to work on: the one named by params.scene (opened
## if needed, when `policy` allows it, or read from its file when
## params.keep_open_scene says other agents are at work), else the scene
## being edited. A Node or a failure.
static func edited_root(params: Dictionary, policy: RefCounted) -> Variant:
	var requested := str(params.get("scene", ""))
	var root := EditorInterface.get_edited_scene_root()
	if requested != "":
		var path: Variant = FbPaths.to_project_path(requested, PackedStringArray(["tscn", "scn"]))
		if FbUtil.is_error(path):
			return path
		if root == null or root.scene_file_path != path:
			var refused: Variant = policy.refuse_path(path)
			if refused != null:
				return refused
			if not ResourceLoader.exists(path):
				return FbUtil.error("not_found", "There is no scene at %s. Create it with flockbay_scene_create." % path)
			if bool(params.get("keep_open_scene", false)):
				return _off_screen_root(path)
			EditorInterface.open_scene_from_path(path)
			root = EditorInterface.get_edited_scene_root()
			if root == null or root.scene_file_path != path:
				return FbUtil.error("open_failed", "Godot could not open %s. %s" % [path, why_unloadable(path)])
		return root
	if root == null:
		return FbUtil.error("no_scene", "No scene is open in the editor. Open one with flockbay_scene_open, or make one with flockbay_scene_create.")
	return root


## Finds a node by its path from the scene root ("." is the root). A Node, or
## a failure that lists what is there instead.
static func find_node(root: Node, path: String, allow_instanced: bool = false) -> Variant:
	var wanted := path.strip_edges()
	if wanted in ["", ".", "./"] or wanted == str(root.name):
		return root
	var node := root.get_node_or_null(NodePath(wanted))
	if node == null and wanted.begins_with(str(root.name) + "/"):
		node = root.get_node_or_null(NodePath(wanted.substr(str(root.name).length() + 1)))
	if node == null:
		return FbUtil.error("not_found", "No node at '%s' in %s. %s" % [path, _scene_label(root), _nearby(root, wanted)])
	if not allow_instanced and not is_editable(root, node):
		if node.owner == null:
			return FbUtil.error("not_editable",
				"'%s' is made by the editor while it runs and is not saved in %s." % [path, _scene_label(root)])
		return FbUtil.error("not_editable",
			"'%s' is part of the instanced scene %s. Change it in that scene, or turn on Editable Children for the instance." % [path, node.owner.scene_file_path])
	return node


static func is_editable(root: Node, node: Node) -> bool:
	if node == root or node.owner == root:
		return true
	return node.owner != null and root.is_editable_instance(node.owner)


static func _scene_label(root: Node) -> String:
	return root.scene_file_path if root.scene_file_path != "" else "the unsaved scene"


static func _nearby(root: Node, wanted: String) -> String:
	var parent: Node = root
	var walked := PackedStringArray()
	for part in wanted.split("/"):
		var next := parent.get_node_or_null(NodePath(part))
		if next == null:
			break
		parent = next
		walked.append(part)
	var names := PackedStringArray()
	for child in parent.get_children():
		if is_editable(root, child):
			names.append(str(child.name))
	var where := "the root" if walked.is_empty() else "'%s'" % "/".join(walked)
	if names.is_empty():
		return "%s has no children." % where.capitalize()
	return "Children of %s: %s." % [where, ", ".join(names)]


static func path_of(root: Node, node: Node) -> String:
	return FbCodec.path_in_scene(root, node)


## Saves the scene being edited, or one worked on from its file. A sentence
## saying what happened.
static func save(root: Node) -> String:
	if is_off_screen(root):
		return _save_off_screen(root)
	if root.scene_file_path == "":
		return "The scene has never been saved, so this change is only in the editor. Save it with flockbay_scene_save and a path."
	if EditorInterface.get_edited_scene_root() != root:
		return "Not saved: another scene became the edited one."
	var err := save_edited_scene()
	if err != OK:
		return "Saving %s failed (error %d)." % [root.scene_file_path, err]
	return "Saved %s." % root.scene_file_path


## Saves a scene worked on from its file back to it. An editor tab open on it
## is reloaded in place, without switching to it, unless it has changes of
## the creator's not yet saved, which a reload would lose.
static func _save_off_screen(root: Node) -> String:
	var path: String = _off_screen[root.get_instance_id()]
	var packed := PackedScene.new()
	var err := packed.pack(root)
	if err != OK:
		return "Saving %s failed: Godot could not pack it (error %d)." % [path, err]
	err = ResourceSaver.save(packed, path)
	if err != OK:
		return "Saving %s failed (error %d)." % [path, err]
	EditorInterface.get_resource_filesystem().update_file(path)
	if path in EditorInterface.get_open_scenes():
		if path in FbCompat.unsaved_scenes():
			return "Saved %s. Its editor tab has unsaved changes of the creator's, so it was not reloaded: saving that tab would put back what it shows." % path
		EditorInterface.reload_scene_from_path(path)
	return "Saved %s; the editor stayed on the scene it had open." % path


## Saves the edited scene in place. An editor without a window cannot draw the
## FileSystem thumbnail, so it saves without one.
static func save_edited_scene() -> Error:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or root.scene_file_path == "":
		return ERR_UNCONFIGURED
	if DisplayServer.get_name() == "headless":
		EditorInterface.save_scene_as(root.scene_file_path, false)
		return OK
	return EditorInterface.save_scene()


## The node and every descendant that `owner` owns, so undo can restore them.
static func owned_nodes(node: Node, owner: Node) -> Array[Node]:
	var out: Array[Node] = []
	if node.owner == owner:
		out.append(node)
	for child in node.get_children():
		out.append_array(owned_nodes(child, owner))
	return out


## A new node of a built-in class or a class declared in the project; never
## one of the editor's own. A Node or a failure.
static func create_node(type: String) -> Variant:
	var wanted := type.strip_edges()
	if ClassDB.class_exists(wanted):
		if not ClassDB.is_parent_class(wanted, "Node"):
			var hint := " Use it as a property value instead." if ClassDB.is_parent_class(wanted, "Resource") else ""
			return FbUtil.error("bad_type", "%s is not a node type.%s" % [wanted, hint])
		if _is_editor_class(wanted):
			return FbUtil.error("bad_type", "%s is part of the Godot editor, not a node a game can use." % wanted)
		if not ClassDB.can_instantiate(wanted) or not ClassDB.is_class_enabled(wanted):
			var options := PackedStringArray()
			for inheriter in FbCodec.game_classes(wanted):
				if ClassDB.can_instantiate(inheriter):
					options.append(inheriter)
			return FbUtil.error("bad_type", "%s cannot be created directly. Pick one of: %s." % [wanted, ", ".join(options.slice(0, 15))])
		return ClassDB.instantiate(wanted)
	var script_path := FbCodec.global_class_path(wanted)
	if script_path != "":
		var script: Script = load(script_path)
		if script is GDScript:
			sync_script_from_disk(script, script_path)
		if script == null or not script.can_instantiate():
			return FbUtil.error("bad_type", "The class %s in %s cannot be created (the script may have errors)." % [wanted, script_path])
		var base := str(script.get_instance_base_type())
		if not ClassDB.is_parent_class(base, "Node"):
			return FbUtil.error("bad_type", "%s (in %s) is not a node class." % [wanted, script_path])
		if _is_editor_class(base):
			return FbUtil.error("bad_type", "%s (in %s) extends %s, part of the Godot editor, not a node a game can use." % [wanted, script_path, base])
		var node: Node = ClassDB.instantiate(base)
		node.set_script(script)
		return node
	var candidates := FbCodec.global_class_names()
	candidates.append_array(FbCodec.game_classes("Node"))
	return FbUtil.error("unknown_type", "Godot has no node type named '%s'.%s" % [wanted, FbCodec.suggest(wanted, candidates)])


static func _is_editor_class(name: String) -> bool:
	return FbCompat.is_editor_class(name)


## An instance of a scene file, ready to add under `root`. A Node or a failure.
static func instantiate_scene(path: String, root: Node) -> Variant:
	var resolved: Variant = FbPaths.to_project_path(path, PackedStringArray(["tscn", "scn", "glb", "gltf", "fbx", "blend", "obj", "dae"]))
	if FbUtil.is_error(resolved):
		return resolved
	if not ResourceLoader.exists(resolved):
		return FbUtil.error("not_found", "There is no scene at %s." % resolved)
	if root.scene_file_path != "" and (resolved == root.scene_file_path or _depends_on(resolved, root.scene_file_path, {})):
		return FbUtil.error("cyclic", "%s contains %s, so it cannot be placed inside it." % [resolved, root.scene_file_path])
	var packed := ResourceLoader.load(resolved) as PackedScene
	if packed == null:
		if resolved.get_extension() in ["tscn", "scn"]:
			return FbUtil.error("bad_type", "Godot could not load %s as a scene. %s" % [resolved, why_unloadable(resolved)])
		return FbUtil.error("bad_type", "%s is not a scene Godot can instance." % resolved)
	var node := packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	if node == null:
		return FbUtil.error("instance_failed", "Godot could not instance %s. %s" % [resolved, why_unloadable(resolved)])
	return node


## Why a scene Godot would not open or instance failed, as far as its files
## tell: the files it names, directly or through the scenes it pulls in, that
## are not in the project. When every one is there, the cause is in the
## editor's log.
static func why_unloadable(path: String) -> String:
	var missing := PackedStringArray()
	_missing_dependencies(path, missing, {})
	if missing.is_empty():
		return "The editor's log says why."
	return "It uses files that are not in the project: %s. Restore them, or point those references at files that exist, then try again." % ", ".join(missing)


static func _missing_dependencies(path: String, missing: PackedStringArray, seen: Dictionary) -> void:
	if seen.has(path):
		return
	seen[path] = true
	for dependency in ResourceLoader.get_dependencies(path):
		var named: String = dependency.get_slice("::", 2) if dependency.contains("::") else dependency
		var uid: String = dependency.get_slice("::", 0) if dependency.begins_with("uid://") else ""
		if named.begins_with("uid://"):
			uid = named
			named = ""
		var by_uid := FbCompat.uid_path(uid) if uid != "" else ""
		var found := ""
		if named != "" and ResourceLoader.exists(named):
			found = named
		elif by_uid.begins_with("res://") and ResourceLoader.exists(by_uid):
			found = by_uid
		if found == "":
			var label := named if named != "" else uid
			if label != "" and not label in missing:
				missing.append(label)
		elif found.get_extension() in ["tscn", "scn"]:
			_missing_dependencies(found, missing, seen)


static func _depends_on(path: String, target: String, seen: Dictionary) -> bool:
	if seen.has(path):
		return false
	seen[path] = true
	for dependency in ResourceLoader.get_dependencies(path):
		var dependency_path := dependency.get_slice("::", 2) if dependency.contains("::") else dependency
		if dependency_path.begins_with("uid://"):
			dependency_path = FbCompat.uid_path(dependency_path)
		if dependency_path == target:
			return true
		if dependency_path.get_extension() in ["tscn", "scn"] and _depends_on(dependency_path, target, seen):
			return true
	return false


## "main_menu" or "main-menu.tscn" becomes "MainMenu".
static func node_name_from_file(path: String) -> String:
	return path.get_file().get_basename().to_pascal_case()


## How a node is named in a sentence: the root by its name, others by path.
static func display_path(root: Node, node: Node) -> String:
	return str(root.name) if node == root else path_of(root, node)


## Brings a loaded script up to date with its file when the file was changed
## outside Godot, unless the script editor holds unsaved changes to it.
static func sync_script_from_disk(script: GDScript, path: String) -> void:
	if path in FbCompat.unsaved_scripts(EditorInterface.get_script_editor()):
		return
	var on_disk := FileAccess.get_file_as_string(path)
	if on_disk != "" and on_disk != script.source_code:
		script.source_code = on_disk
		script.reload(true)
