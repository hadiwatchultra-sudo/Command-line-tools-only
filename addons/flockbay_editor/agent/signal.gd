@tool
extends RefCounted
## Lists, connects and disconnects signals between nodes of the scene being
## edited: `editor.signal.list`, `.connect` and `.disconnect`. Connections made
## here are saved with the scene, like the ones made in the editor's Node
## dock. Each change is one action in the editor's undo history, named
## "Flockbay: <what>", and the scene is saved after it.
##
## A change to a scene that is Flockbay's own, or to the live world the editor
## mounts under the main scene, is refused in words before anything changes
## (`policy.gd`).

const TOPIC := "signal"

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
		"list":
			return list(params)
		"connect":
			return connect_signal(params)
		"disconnect":
			return disconnect_signal(params)
	return FbUtil.error("unknown_method", "The editor has no signal request called %s." % verb)


func list(params: Dictionary) -> Variant:
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	var found: Variant = FbScene.find_node(root, str(params.get("node", ".")), true)
	if FbUtil.is_error(found):
		return found
	var node: Node = found
	var script_signals := {}
	var script: Script = node.get_script()
	if script != null:
		for entry in script.get_script_signal_list():
			script_signals[entry["name"]] = true

	var signals := []
	for entry in node.get_signal_list():
		var name: String = entry["name"]
		var arguments := PackedStringArray()
		for argument in entry["args"]:
			var type := type_string(int(argument["type"]))
			if int(argument["type"]) == TYPE_OBJECT and str(argument["class_name"]) != "":
				type = str(argument["class_name"])
			arguments.append("%s: %s" % [argument["name"], type])
		var connections := []
		for connection in node.get_signal_connection_list(name):
			if not int(connection["flags"]) & CONNECT_PERSIST:
				continue
			var callable: Callable = connection["callable"]
			var target: Object = callable.get_object()
			connections.append({
				"to": FbScene.display_path(root, target) if target is Node and (target == root or root.is_ancestor_of(target)) else str(target),
				"method": str(callable.get_method()),
				"flags": int(connection["flags"]),
			})
		signals.append({
			"name": name,
			"arguments": arguments,
			"from_script": script_signals.has(name),
			"connections": connections,
		})
	return {"node": FbScene.display_path(root, node), "type": FbCodec.type_name(node), "signals": signals}


func connect_signal(params: Dictionary) -> Variant:
	var resolved: Variant = _resolve(params)
	if FbUtil.is_error(resolved):
		return resolved
	var source: Node = resolved["source"]
	var target: Node = resolved["target"]
	var root: Node = resolved["root"]
	var signal_name: String = resolved["signal"]
	var method: String = resolved["method"]

	var method_exists := _has_method(target, method)
	var where: String = (target.get_script() as Script).resource_path if target.get_script() != null else "it has no script"
	var callable := Callable(target, method)
	var binds: Variant = params.get("binds", [])
	if binds is Array and not binds.is_empty():
		# Godot 4.7.2 connects a bound callable only to a method that exists.
		if not method_exists:
			return FbUtil.error("no_method", "%s has no method %s yet (%s), and Godot connects a signal with binds only to a method that exists. Add the method first, or connect without binds." % [FbScene.display_path(root, target), method, where])
		callable = callable.bindv(FbCodec.untyped(binds))
	if source.is_connected(signal_name, callable):
		return FbUtil.error("exists", "%s.%s is already connected to %s.%s." % [FbScene.display_path(root, source), signal_name, FbScene.display_path(root, target), method])
	var flags := CONNECT_PERSIST
	if bool(params.get("deferred", false)):
		flags |= CONNECT_DEFERRED
	if bool(params.get("one_shot", false)):
		flags |= CONNECT_ONE_SHOT

	var ur = FbScene.changes_for(root)
	ur.create_action(FbScene.action(params, "Connect %s.%s" % [source.name, signal_name]), UndoRedo.MERGE_DISABLE, root)
	ur.add_do_method(source, "connect", signal_name, callable, flags)
	ur.add_undo_method(source, "disconnect", signal_name, callable)
	ur.commit_action()
	if not source.is_connected(signal_name, callable):
		return FbUtil.error("connect_failed", "Godot did not connect %s.%s to %s.%s, so the scene was not saved. The editor's log says why." % [FbScene.display_path(root, source), signal_name, FbScene.display_path(root, target), method])

	var notes := PackedStringArray()
	if not method_exists:
		notes.append("%s has no method %s yet (%s). Add it, or the connection fails when the signal fires." % [FbScene.display_path(root, target), method, where])
	return {
		"connected": "%s.%s -> %s.%s" % [FbScene.display_path(root, source), signal_name, FbScene.display_path(root, target), method],
		"notes": notes,
		"saved": FbScene.save(root),
	}


func disconnect_signal(params: Dictionary) -> Variant:
	var resolved: Variant = _resolve(params)
	if FbUtil.is_error(resolved):
		return resolved
	var source: Node = resolved["source"]
	var target: Node = resolved["target"]
	var root: Node = resolved["root"]
	var signal_name: String = resolved["signal"]
	var method: String = resolved["method"]
	for connection in source.get_signal_connection_list(signal_name):
		var callable: Callable = connection["callable"]
		if callable.get_object() == target and str(callable.get_method()) == method:
			var ur = FbScene.changes_for(root)
			ur.create_action(FbScene.action(params, "Disconnect %s.%s" % [source.name, signal_name]), UndoRedo.MERGE_DISABLE, root)
			ur.add_do_method(source, "disconnect", signal_name, callable)
			ur.add_undo_method(source, "connect", signal_name, callable, int(connection["flags"]))
			ur.commit_action()
			return {
				"disconnected": "%s.%s -> %s.%s" % [FbScene.display_path(root, source), signal_name, FbScene.display_path(root, target), method],
				"saved": FbScene.save(root),
			}
	return FbUtil.error("not_found", "%s.%s is not connected to %s.%s." % [FbScene.display_path(root, source), signal_name, FbScene.display_path(root, target), method])


## The scene, both ends and the names, once the scene and both nodes may be
## changed; a failure otherwise.
func _resolve(params: Dictionary) -> Variant:
	var refused: Variant = policy.refuse_before_arrival()
	if refused != null:
		return refused
	var root: Variant = FbScene.edited_root(params, policy)
	if FbUtil.is_error(root):
		return root
	refused = policy.refuse_scene(root)
	if refused != null:
		return refused
	var source: Variant = _scene_node(root, str(params.get("from", ".")))
	if FbUtil.is_error(source):
		return source
	var target: Variant = _scene_node(root, str(params.get("to", ".")))
	if FbUtil.is_error(target):
		return target
	var signal_name := str(params.get("signal", "")).strip_edges()
	var method := str(params.get("method", "")).strip_edges()
	if signal_name == "" or method == "":
		return FbUtil.error("bad_request", "Pass signal and method.")
	if not (source as Node).has_signal(signal_name):
		var names := PackedStringArray()
		for entry in (source as Node).get_signal_list():
			names.append(entry["name"])
		return FbUtil.error("unknown_signal", "%s has no signal '%s'.%s" % [FbCodec.type_name(source), signal_name, FbCodec.suggest(signal_name, names)])
	if not method.is_valid_identifier():
		return FbUtil.error("bad_request", "'%s' is not a valid method name." % method)
	return {"root": root, "source": source, "target": target, "signal": signal_name, "method": method}


## A node the scene saves, at `path`, once it may be changed; else a failure.
func _scene_node(root: Node, path: String) -> Variant:
	return FbScene.find_node(root, path)


## Whether the target's class or its script (with the scripts it extends)
## declares `method`. A script's own functions are read from its method list:
## on a Script object, Godot 4.7.2's has_method answers only for static ones.
func _has_method(target: Node, method: String) -> bool:
	if ClassDB.class_has_method(target.get_class(), method):
		return true
	var script: Script = target.get_script()
	if script == null:
		return false
	for entry in script.get_script_method_list():
		if str(entry["name"]) == method:
			return true
	return false
