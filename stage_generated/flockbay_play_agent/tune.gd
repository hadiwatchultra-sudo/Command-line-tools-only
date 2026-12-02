extends RefCounted

## The values a creator turns while the game runs: every exported property of
## the live tree, read with the hints Godot keeps for the Inspector, and set on
## every node that shares it.
##
## Nodes share one knob set when the same file made them: every instance of a
## packed scene (and the same node inside each instance) is one set, so twelve
## enemies tune as one; a node of the current scene is a set of its own; a node
## made in code with no scene is grouped by its script. A saved Resource held in
## an exported property (a `.tres`) is a set of its own, shared by everything
## that holds it. Nothing here knows a property by name: what is listed is what
## the game exports.
##
## A value set here lasts until the run ends or `clear` takes it back; no file
## is written. Nodes that join the tree later from the same file get the values
## set so far, before their own _ready runs, so the next wave of enemies spawns
## tuned.
##
## Values travel as JSON a panel can draw without parsing Godot text: numbers
## and booleans as they are, a colour as "#rrggbbaa", a vector as a list of its
## components, an enum as its value with the options beside it. Each value also
## comes as `literal`, the text Godot writes for it in a scene file
## (`var_to_str`), which Keep writes as it is.

const TOPIC := "tune"
const Codec := preload("codec.gd")
const TreeReader := preload("tree.gd")
## The most knobs one listing answers with; the rest are cut and said so.
const KNOB_LIMIT := 400
## The property types a knob can be, by the word the panel draws them by.
const KNOB_TYPES := {
	TYPE_BOOL: "bool",
	TYPE_INT: "int",
	TYPE_FLOAT: "float",
	TYPE_COLOR: "color",
	TYPE_VECTOR2: "vector2",
	TYPE_VECTOR2I: "vector2i",
	TYPE_VECTOR3: "vector3",
	TYPE_VECTOR3I: "vector3i",
}
const SECTION_USAGE := PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP | PROPERTY_USAGE_CATEGORY

var _agent: Node
## Set id -> {property -> value set this run}, re-applied to nodes that join.
var _overrides := {}
## Set id -> {property -> {"first": the value the set's first member had
## before Tune changed it, "by": {member instance id -> that member's own}}}:
## members of one set can start from different values (an instance the scene
## overrides), and each goes back to its own.
var _originals := {}
## Set id -> {property -> its property info}, from the last listing, so a set
## with no live node can still convert a value.
var _infos := {}
## Set id -> the live nodes of the set at the last listing (weak references).
var _members := {}
var _watching := false


func _init(agent: Node) -> void:
	_agent = agent


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"list":
			return list(params)
		"set":
			return set_value(params)
		"clear":
			return clear(params)
	return _agent.failure("unknown_method", "The running game's tune answers list, set and clear, not '%s'." % verb)


## Every knob set in the running game, in tree order: `scope` "scene" (the
## current scene and everything under it, by default) or "all" (the whole tree,
## autoloads included). Answers {scope, scene, sets, knobs, cut}.
func list(params: Dictionary) -> Variant:
	var scope := str(params.get("scope", "scene"))
	if scope != "scene" and scope != "all":
		return _agent.failure("bad_request", "Pass scope \"scene\" or \"all\", not '%s'." % scope)
	var tree := _agent.get_tree()
	var start: Node = tree.root if scope == "all" else tree.current_scene
	var scene_path := tree.current_scene.scene_file_path if tree.current_scene != null else ""
	var sets := {}
	var order: Array[String] = []
	if start != null:
		_collect(start, sets, order, {})
	var answer_sets := []
	var count := 0
	var cut := false
	_members.clear()
	for id in order:
		var entry: Dictionary = sets[id]
		var knobs: Array = entry["knobs"]
		if count + knobs.size() > KNOB_LIMIT:
			cut = true
			knobs = knobs.slice(0, maxi(KNOB_LIMIT - count, 0))
			if knobs.is_empty():
				break
		count += knobs.size()
		var listed: Dictionary = entry["listed"]
		listed["knobs"] = knobs
		answer_sets.append(listed)
		var refs := []
		for member in entry["objects"]:
			refs.append(weakref(member))
		_members[id] = refs
		if cut:
			break
	# Members that join from now on are recorded as they join, so a set made
	# after this listing reaches the enemies spawned in between.
	_watch()
	return {"scope": scope, "scene": scene_path, "sets": answer_sets, "knobs": count, "cut": cut}


## Sets `property` of the set `id` to `value` on every live member, and keeps
## it for members that join later. Answers {id, property, applied, value}.
func set_value(params: Dictionary) -> Variant:
	var id := str(params.get("id", ""))
	var property := str(params.get("property", ""))
	if id.is_empty() or property.is_empty():
		return _agent.failure("bad_request", "Pass id (a knob set's id from list) and property.")
	if not params.has("value"):
		return _agent.failure("bad_request", "Pass value: the value to set %s to." % property)
	var members := _live_members(id)
	var info := _info_for(id, property, members)
	if info.is_empty():
		return _agent.failure("unknown_property", "%s is not a value this game exports on %s. List again: the game may have changed." % [property, id])
	var scene := _agent.get_tree().current_scene
	var converted: Variant = Codec.from_json(params["value"], info, scene)
	if Codec.is_error(converted):
		return _agent.failure("type_mismatch", str(Codec.error_body(converted)["message"]))
	var overrides: Dictionary = _slot(_overrides, id, {})
	overrides[property] = converted
	_watch()
	for member in members:
		_remember_original(id, property, member)
		member.set(property, converted)
	var now: Variant = members[0].get(property) if not members.is_empty() else converted
	return {"id": id, "property": property, "applied": members.size(), "value": _encode(now), "literal": var_to_str(now)}


## Takes back what Tune set: on the set `id`, or on every set when none is
## named. Live members get the value the run had before; nothing is re-applied
## to members that join later. Answers {cleared}.
func clear(params: Dictionary) -> Variant:
	var asked := str(params.get("id", "")) if params.get("id") != null else ""
	var ids: Array = [asked] if not asked.is_empty() else _overrides.keys()
	var cleared := 0
	for id in ids:
		if not _overrides.has(id):
			continue
		var originals: Dictionary = _originals.get(id, {})
		var members := _live_members(id)
		for property in (_overrides[id] as Dictionary).keys():
			if originals.has(property):
				var original: Dictionary = originals[property]
				var by: Dictionary = original["by"]
				for member in members:
					member.set(property, by.get(member.get_instance_id(), original["first"]))
			cleared += 1
		_overrides.erase(id)
		_originals.erase(id)
	return {"cleared": cleared}


# --- Walking the tree ----------------------------------------------------------

func _collect(node: Node, sets: Dictionary, order: Array[String], described: Dictionary) -> void:
	if TreeReader.is_app_layer(node):
		return
	var script: Script = node.get_script()
	if script != null:
		var knob_infos: Array = described.get(script, [])
		if not described.has(script):
			knob_infos = _knob_infos(node)
			described[script] = knob_infos
		if not knob_infos.is_empty():
			var identity := _identity(node)
			var id: String = identity["id"]
			if not sets.has(id):
				order.append(id)
				var listed := identity.duplicate()
				listed["name"] = _set_name(node, identity)
				listed["path"] = str(node.get_path())
				listed["script"] = script.resource_path
				listed["count"] = 0
				sets[id] = {"listed": listed, "objects": [], "knobs": _describe(id, node, knob_infos)}
			var entry: Dictionary = sets[id]
			entry["objects"].append(node)
			entry["listed"]["count"] = int(entry["listed"]["count"]) + 1
			if (entry["objects"] as Array).size() > 1:
				_mark_mixed(entry["knobs"], node)
		_collect_resources(node, sets, order)
	for child in node.get_children():
		_collect(child, sets, order, described)


## A saved Resource an exported property holds, with exported values of its
## own, is listed once however many nodes hold it.
func _collect_resources(node: Node, sets: Dictionary, order: Array[String]) -> void:
	for info in node.get_property_list():
		var usage := int(info["usage"])
		if int(info["type"]) != TYPE_OBJECT or not (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) or not (usage & PROPERTY_USAGE_EDITOR):
			continue
		var held: Variant = node.get(info["name"])
		if not held is Resource or not is_instance_valid(held):
			continue
		var resource: Resource = held
		var path := resource.resource_path
		if not path.begins_with("res://") or path.contains("::"):
			continue
		var id := path
		if sets.has(id) or resource.get_script() == null:
			continue
		var knob_infos := _knob_infos(resource)
		if knob_infos.is_empty():
			continue
		order.append(id)
		sets[id] = {
			"listed": {"id": id, "kind": "resource", "resource": path, "name": path.get_file().get_basename().capitalize(), "path": str(node.get_path()) + ":" + str(info["name"]), "script": resource.get_script().resource_path, "count": 1},
			"objects": [resource],
			"knobs": _describe(id, resource, knob_infos),
		}


## Which set a node is in. A node a packed scene was instanced as is that
## scene's set; a node inside an instance, or inside the current scene, is its
## owner's scene and its path there; a node made in code with no scene is its
## script's set; anything else is the node alone.
static func _identity(node: Node) -> Dictionary:
	if not node.scene_file_path.is_empty():
		return {"id": node.scene_file_path + "#.", "kind": "scene", "scene": node.scene_file_path, "node": "."}
	var owner := node.owner
	if owner != null and not owner.scene_file_path.is_empty():
		var inner := str(owner.get_path_to(node))
		return {"id": owner.scene_file_path + "#" + inner, "kind": "scene", "scene": owner.scene_file_path, "node": inner}
	var script: Script = node.get_script()
	if script != null and script.resource_path.begins_with("res://") and not script.resource_path.contains("::"):
		return {"id": "script:" + script.resource_path, "kind": "script", "script": script.resource_path}
	return {"id": "node:" + str(node.get_path()), "kind": "node"}


## What a set is called: an instanced scene by its file (every enemy is
## "Enemy", whatever the instance is named), anything else by its node's name.
func _set_name(node: Node, identity: Dictionary) -> String:
	if identity["kind"] == "scene" and identity["node"] == ".":
		var current := _agent.get_tree().current_scene
		if current != null and identity["scene"] == current.scene_file_path:
			return str(node.name)
		return str(identity["scene"]).get_file().get_basename().capitalize()
	if identity["kind"] == "script":
		return str(identity["script"]).get_file().get_basename().capitalize()
	return str(node.name)


## The exported properties of an object that can be knobs, each with the
## group and subgroup it sits under, in the order the script declares them.
static func _knob_infos(object: Object) -> Array:
	var out := []
	var group := ""
	var subgroup := ""
	for info in object.get_property_list():
		var usage := int(info["usage"])
		if usage & PROPERTY_USAGE_CATEGORY:
			group = ""
			subgroup = ""
			continue
		if usage & PROPERTY_USAGE_GROUP:
			group = str(info["name"])
			subgroup = ""
			continue
		if usage & PROPERTY_USAGE_SUBGROUP:
			subgroup = str(info["name"])
			continue
		if not (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) or not (usage & PROPERTY_USAGE_EDITOR):
			continue
		if usage & PROPERTY_USAGE_READ_ONLY:
			continue
		var type := int(info["type"])
		var hint := int(info["hint"])
		var enum_string := type == TYPE_STRING and hint == PROPERTY_HINT_ENUM
		if not KNOB_TYPES.has(type) and not enum_string:
			continue
		if type == TYPE_INT and hint == PROPERTY_HINT_FLAGS:
			continue
		var described: Dictionary = info.duplicate()
		described["group"] = group
		described["subgroup"] = subgroup
		out.append(described)
	return out


## One knob per info, read off `object`, the set's first member. Each info is
## kept for converting values set later.
func _describe(id: String, object: Object, knob_infos: Array) -> Array:
	var knobs := []
	var infos: Dictionary = _slot(_infos, id, {})
	var overridden: Dictionary = _originals.get(id, {})
	for info in knob_infos:
		var name := str(info["name"])
		infos[name] = info
		var knob := {
			"property": name,
			"type": _knob_type(info),
			"value": _encode(object.get(name)),
			"literal": var_to_str(object.get(name)),
			"group": info["group"],
			"subgroup": info["subgroup"],
		}
		var hint := int(info["hint"])
		var hint_string := str(info["hint_string"])
		if hint == PROPERTY_HINT_RANGE:
			_add_range(knob, hint_string)
		elif hint == PROPERTY_HINT_ENUM:
			knob["options"] = _options(hint_string, int(info["type"]) == TYPE_STRING)
		if overridden.has(name):
			knob["initial"] = _encode(overridden[name]["first"])
		knobs.append(knob)
	return knobs


## Notes on each knob whose value on `node` differs from the set's first
## member: the members do not all hold one value.
static func _mark_mixed(knobs: Array, node: Node) -> void:
	for knob in knobs:
		if knob.get("mixed", false):
			continue
		if not Codec.same(_encode(node.get(knob["property"])), knob["value"]):
			knob["mixed"] = true


static func _knob_type(info: Dictionary) -> String:
	if int(info["hint"]) == PROPERTY_HINT_ENUM:
		return "enum"
	return KNOB_TYPES.get(int(info["type"]), "")


## A range hint as the Inspector reads it: "min,max[,step][,or_greater]
## [,or_less][,exp][,hide_slider][,radians_as_degrees][,degrees][,suffix:unit]".
static func _add_range(knob: Dictionary, hint_string: String) -> void:
	var parts := hint_string.split(",", false)
	var numbers := []
	var range_entry := {}
	for raw in parts:
		var part := raw.strip_edges()
		if part.begins_with("suffix:"):
			knob["unit"] = part.trim_prefix("suffix:")
		elif part == "or_greater" or part == "or_less" or part == "exp" or part == "hide_slider":
			range_entry[part.to_camel_case()] = true
		elif part == "radians_as_degrees" or part == "radians":
			knob["radians"] = true
		elif part.is_valid_float() and numbers.size() < 3:
			numbers.append(part.to_float())
	if numbers.size() >= 2:
		range_entry["min"] = numbers[0]
		range_entry["max"] = numbers[1]
		if numbers.size() == 3:
			range_entry["step"] = numbers[2]
		knob["range"] = range_entry


## An enum hint's options: "Walk,Run:4,Fly" is Walk 0, Run 4, Fly 5. A string
## property's options are its own words.
static func _options(hint_string: String, words: bool) -> Array:
	var out := []
	var next := 0
	for raw in hint_string.split(",", false):
		var entry := raw.strip_edges()
		var colon := entry.rfind(":")
		var name := entry
		var value: Variant = next
		if colon > 0 and entry.substr(colon + 1).is_valid_int():
			name = entry.substr(0, colon)
			value = entry.substr(colon + 1).to_int()
		if words:
			value = name
		else:
			next = int(value) + 1
		out.append({"name": name, "value": value})
	return out


# --- Values --------------------------------------------------------------------

## A value as the panel draws it: a colour as "#rrggbbaa", a vector as its
## components, a number that is not finite as null.
static func _encode(value: Variant) -> Variant:
	match typeof(value):
		TYPE_COLOR:
			return "#" + (value as Color).to_html(true)
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return [value.x, value.y]
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return [value.x, value.y, value.z]
		TYPE_FLOAT:
			return value if is_finite(value) else null
	return value


## The live members of a set: those the last listing found that are still
## there, and any that joined since (they were recorded as they joined). A set
## not listed yet is found by walking the tree.
func _live_members(id: String) -> Array:
	if not _members.has(id):
		var sets := {}
		var order: Array[String] = []
		_collect(_agent.get_tree().root, sets, order, {})
		_members.clear()
		for found in order:
			var refs := []
			for member in sets[found]["objects"]:
				refs.append(weakref(member))
			_members[found] = refs
	var live := []
	var kept := []
	for ref in _members.get(id, []):
		var member: Variant = ref.get_ref()
		if member != null and (not member is Node or (member as Node).is_inside_tree()):
			live.append(member)
			kept.append(ref)
	_members[id] = kept
	return live


func _info_for(id: String, property: String, members: Array) -> Dictionary:
	var known: Dictionary = _infos.get(id, {})
	if known.has(property):
		return known[property]
	if members.is_empty():
		return {}
	for info in _knob_infos(members[0]):
		if info["name"] == property:
			return info
	return {}


## Watches the tree for nodes joining from the first listing on: a node that
## joins a known set is recorded as a member, and gets the values set so far
## before its _ready runs.
func _watch() -> void:
	if _watching:
		return
	_watching = true
	_agent.get_tree().node_added.connect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if node.get_script() == null or TreeReader.is_app_layer(node):
		return
	var id: String = _identity(node)["id"]
	if _overrides.has(id):
		var overrides: Dictionary = _overrides[id]
		for property in overrides:
			_remember_original(id, property, node)
			node.set(property, overrides[property])
	if _members.has(id) or _overrides.has(id):
		(_slot(_members, id, []) as Array).append(weakref(node))


## Keeps what `member` held for `property` before Tune first changed it.
func _remember_original(id: String, property: String, member: Object) -> void:
	var originals: Dictionary = _slot(_originals, id, {})
	if not originals.has(property):
		originals[property] = {"first": member.get(property), "by": {}}
	var by: Dictionary = originals[property]["by"]
	if not by.has(member.get_instance_id()):
		by[member.get_instance_id()] = member.get(property)


## `dictionary[key]`, put there as `empty` first when missing
## (Dictionary.get_or_add, which Godot 4.3 added).
static func _slot(dictionary: Dictionary, key: Variant, empty: Variant) -> Variant:
	if not dictionary.has(key):
		dictionary[key] = empty
	return dictionary[key]
