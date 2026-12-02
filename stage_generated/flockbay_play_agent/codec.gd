extends RefCounted

## Converts between Godot values and the JSON an agent reads and writes, inside
## the running game.
##
## To JSON: null, booleans, numbers and strings stay as they are. Other
## built-in values become their Godot literal, such as "Vector2(1, 2)", which
## from_json accepts back. A resource saved in its own file becomes its
## res:// path. A resource stored inside a scene becomes
## {"type": ..., "properties": {...}}. A node becomes {"node": <path>}. A
## listing shows each value short instead (`brief`): a resource as one line,
## and any value cut at BRIEF_CHARACTERS.
##
## From JSON: a value is converted to the type the property declares. Godot
## literals ("Vector3(0, 1, 0)"), arrays ([0, 1, 0]), objects ({"x": 0}),
## colour names and hex codes, enum names, and res:// paths for resources are
## accepted. Literals that would create objects are refused: a resource comes
## from a project file, or from {"type": ..., "properties": {...}} naming a
## built-in class or a class declared in the project.
##
## It stands alone and uses nothing that exists only in the editor, so every
## Play carries it, a received game included, whether or not the project has
## the editor's add-on.
##
## A problem is returned as the value of `error()`, never raised; the handler
## that called it turns it into the agent's answer.

const ERROR_KEY := "__flockbay_codec_error__"
const MAX_ITEMS := 64
const MAX_DEPTH := 3
const _UNSAFE_LITERALS := ["Object(", "Resource(", "ExtResource(", "SubResource(", "Callable(", "Signal("]
const _SKIPPED_PROPERTIES := ["script", "resource_path", "resource_local_to_scene", "resource_scene_unique_id"]


static func error(code: String, message: String) -> Dictionary:
	return {ERROR_KEY: {"code": code, "message": message}}


static func is_error(value: Variant) -> bool:
	return value is Dictionary and (value as Dictionary).has(ERROR_KEY)


static func error_body(value: Dictionary) -> Dictionary:
	return value[ERROR_KEY]


# --- Godot to JSON -----------------------------------------------------------

static func to_json(value: Variant, scene_root: Node = null, depth: int = 0) -> Variant:
	var type := typeof(value)
	match type:
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return value
		TYPE_FLOAT:
			if is_nan(value) or is_inf(value):
				return var_to_str(value)
			return value
		TYPE_STRING_NAME, TYPE_NODE_PATH:
			return str(value)
		TYPE_OBJECT:
			return _object_to_json(value, scene_root, depth)
		TYPE_ARRAY:
			var items: Array = value
			var out := []
			for i in mini(items.size(), MAX_ITEMS):
				out.append(to_json(items[i], scene_root, depth + 1))
			if items.size() > MAX_ITEMS:
				out.append("... %d more" % (items.size() - MAX_ITEMS))
			return out
		TYPE_DICTIONARY:
			var entries: Dictionary = value
			var out := {}
			var count := 0
			for key in entries:
				if count >= MAX_ITEMS:
					out["..."] = "%d more entries" % (entries.size() - MAX_ITEMS)
					break
				var name: String = str(key) if (key is String or key is StringName) else var_to_str(key)
				out[name] = to_json(entries[key], scene_root, depth + 1)
				count += 1
			return out
	if type >= TYPE_PACKED_BYTE_ARRAY and type <= TYPE_PACKED_VECTOR4 and value.size() > MAX_ITEMS:
		return "%s with %d items" % [type_string(type), value.size()]
	return var_to_str(value)


## `[values, depth]` of a value made by to_json, counted as the line to the
## agent's tools counts it: every array, object and plain value is one value,
## and depth is how many levels it nests below itself.
static func json_size(value: Variant) -> Array:
	var items: Array = []
	if value is Array:
		items = value
	elif value is Dictionary:
		items = (value as Dictionary).values()
	var values := 1
	var depth := 0
	for item in items:
		var inner: Array = json_size(item)
		values += int(inner[0])
		depth = maxi(depth, int(inner[1]) + 1)
	return [values, depth]


## Like to_json, and shows an enum property's value by its option name,
## which from_json accepts back.
static func property_to_json(value: Variant, info: Dictionary, scene_root: Node = null, depth: int = 0) -> Variant:
	if value is int and int(info.get("hint", PROPERTY_HINT_NONE)) == PROPERTY_HINT_ENUM:
		for entry in _enum_entries(str(info.get("hint_string", "")), false):
			if entry[1] == value:
				return entry[0]
	return to_json(value, scene_root, depth)


static func _object_to_json(object: Variant, scene_root: Node, depth: int) -> Variant:
	if object == null or not is_instance_valid(object):
		return null
	if object is Resource:
		var resource: Resource = object
		if is_file_resource(resource):
			return resource.resource_path
		var out := {"type": type_name(resource)}
		if depth < MAX_DEPTH:
			var properties := changed_properties(resource, scene_root, depth + 1)
			if not properties.is_empty():
				out["properties"] = properties
		return out
	if object is Node:
		var node: Node = object
		if scene_root != null and (node == scene_root or scene_root.is_ancestor_of(node)):
			return {"node": path_in_scene(scene_root, node)}
		return {"node": str(node.get_path()) if node.is_inside_tree() else str(node.name)}
	return {"type": (object as Object).get_class()}


static func is_file_resource(resource: Resource) -> bool:
	return resource.resource_path != "" and not resource.resource_path.contains("::")


static func path_in_scene(scene_root: Node, node: Node) -> String:
	return "." if node == scene_root else str(scene_root.get_path_to(node))


## The class a person would name: the script's class_name, else the engine class.
static func type_name(object: Object) -> String:
	var script: Script = object.get_script()
	while script != null:
		var global := global_name(script)
		if global != "":
			return global
		script = script.get_base_script()
	return object.get_class()


static func is_stored(info: Dictionary) -> bool:
	var usage: int = info["usage"]
	if usage & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_SUBGROUP):
		return false
	return (usage & PROPERTY_USAGE_STORAGE) != 0


## Stored properties whose value differs from the default, most specific
## class first. Node3D's transform is reported as position, rotation_degrees
## and scale.
static func changed_properties(object: Object, scene_root: Node = null, depth: int = 0) -> Dictionary:
	var out := {}
	for entry in changed_entries(object):
		out[entry[0]] = property_to_json(entry[1], entry[2], scene_root, depth)
	return out


## `[name, value, info]` for every stored property whose value differs from
## the default, most specific class first, each name once. Node3D's transform
## comes as position, rotation_degrees and scale, each only when not at rest.
static func changed_entries(object: Object) -> Array:
	var script: Script = object.get_script()
	var script_names := {}
	if script != null:
		for info in script.get_script_property_list():
			script_names[info["name"]] = true

	var groups: Array = [[]]
	for info in object.get_property_list():
		var usage: int = info["usage"]
		if usage & PROPERTY_USAGE_CATEGORY:
			groups.append([])
			continue
		if not is_stored(info):
			continue
		var name: String = info["name"]
		if name in _SKIPPED_PROPERTIES or name.begins_with("metadata/_"):
			continue
		var value: Variant = object.get(name)
		var default: Variant
		if script_names.has(name):
			default = script.get_property_default_value(name)
		else:
			default = property_default(object.get_class(), name)
		if same(value, default):
			continue
		if name == "transform" and object is Node3D:
			var node_3d: Node3D = object
			if not node_3d.position.is_zero_approx():
				groups[-1].append(["position", node_3d.position, {}])
			if not node_3d.rotation_degrees.is_zero_approx():
				groups[-1].append(["rotation_degrees", node_3d.rotation_degrees, {}])
			if not node_3d.scale.is_equal_approx(Vector3.ONE):
				groups[-1].append(["scale", node_3d.scale, {}])
			continue
		groups[-1].append([name, value, info])

	var out := []
	var seen := {}
	for i in range(groups.size() - 1, -1, -1):
		for entry: Array in groups[i]:
			if not seen.has(entry[0]):
				seen[entry[0]] = true
				out.append(entry)
	return out


# --- One short line per value ------------------------------------------------

## The most characters one value takes in a listing or an overview read. A
## longer one is cut there and says how long it was.
const BRIEF_CHARACTERS := 200
## The most of a resource's own values its line names.
const BRIEF_PARTS := 4
## The most entries of a collection a line names.
const BRIEF_NAMES := 5
## The longest plain value a resource's line names as it is.
const BRIEF_VALUE_CHARACTERS := 64


## A property's value as a listing shows it: `[value, shortened]`. A resource
## is one line (brief_resource); an array or dictionary is as to_json makes
## it, with every resource in it one line; any other value is as
## property_to_json makes it. A value whose text runs past BRIEF_CHARACTERS
## is cut there and says how long it was. `shortened` is true when something
## was left out: a read that names the property returns it whole.
static func brief(value: Variant, info: Dictionary, scene_root: Node = null) -> Array:
	var described := [false]
	var shown: Variant = _brief_json(value, info, scene_root, described)
	var text: String = shown if shown is String else JSON.stringify(shown)
	if text.length() > BRIEF_CHARACTERS:
		return ["%s… (cut from %s characters)" % [text.left(BRIEF_CHARACTERS), count_words(text.length())], true]
	return [shown, described[0]]


static func _brief_json(value: Variant, info: Dictionary, scene_root: Node, described: Array) -> Variant:
	if typeof(value) == TYPE_OBJECT and is_instance_valid(value) and value is Resource:
		if not is_file_resource(value):
			described[0] = true
		return brief_resource(value, scene_root)
	if value is Array:
		var items: Array = value
		var out := []
		for i in mini(items.size(), MAX_ITEMS):
			out.append(_brief_json(items[i], {}, scene_root, described))
		if items.size() > MAX_ITEMS:
			out.append("... %d more" % (items.size() - MAX_ITEMS))
		return out
	if value is Dictionary:
		var entries: Dictionary = value
		var out := {}
		var count := 0
		for key in entries:
			if count >= MAX_ITEMS:
				out["..."] = "%d more entries" % (entries.size() - MAX_ITEMS)
				break
			var name: String = str(key) if (key is String or key is StringName) else var_to_str(key)
			out[name] = _brief_json(entries[key], {}, scene_root, described)
			count += 1
		return out
	return property_to_json(value, info, scene_root)


## A resource as one line. One saved in its own file is that file and its
## class. One stored inside a scene or a model is its class, its name, the
## file it came from (when that is not `scene_root`'s own scene) and what it
## holds (`held`), such as `AnimationLibrary from res://hero.glb (_data:
## 9 × Animation (Idle, Walk, Run, Jump, Fall and 4 more))`.
static func brief_resource(resource: Resource, scene_root: Node = null) -> String:
	if is_file_resource(resource):
		return "%s (%s)" % [resource.resource_path, type_name(resource)]
	var words := type_name(resource)
	if resource.resource_name != "":
		words += " \"%s\"" % resource.resource_name
	var source := resource.resource_path.get_slice("::", 0)
	if source != "" and (scene_root == null or source != scene_root.scene_file_path):
		words += " from " + source
	var parts := held(resource, scene_root)
	return words + (" (%s)" % "; ".join(parts) if not parts.is_empty() else "")


## What an object holds, one short part per stored value that differs from
## its default, most specific class first: a collection by how many entries
## it has, of what, and the names of the first of them; a resource by its
## file, else its class and name; a node by its path; a plain value as it is
## when short, else its type and length. Values numbered as
## `<list>/<n>/<field>`, such as an Animation's tracks or a mesh's surface
## materials, are one part that counts them. At most BRIEF_PARTS parts, then
## one saying how many more.
static func held(object: Object, scene_root: Node = null) -> PackedStringArray:
	var order := []
	var lists := {}
	for entry in changed_entries(object):
		var name: String = entry[0]
		if name == "resource_name":
			continue
		var numbered := _numbered(name)
		if numbered.is_empty():
			order.append(entry)
			continue
		var list: String = numbered[0]
		if not lists.has(list):
			lists[list] = {}
			order.append([list])
		lists[list][numbered[1]] = true
	var parts := PackedStringArray()
	for item: Array in order.slice(0, BRIEF_PARTS):
		if item.size() == 1:
			parts.append("%s: %s" % [item[0], count_words(lists[item[0]].size())])
		else:
			parts.append(_part(item[0], item[1], item[2], scene_root))
	if order.size() > BRIEF_PARTS:
		parts.append("%d more" % (order.size() - BRIEF_PARTS))
	return parts


## `[list, index]` for a property numbered as `<list>/<n>` or
## `<list>/<n>/<field>`, else empty.
static func _numbered(name: String) -> Array:
	var segments := name.split("/")
	for i in range(1, segments.size()):
		if segments[i].is_valid_int():
			return ["/".join(segments.slice(0, i)), segments[i]]
	return []


static func _part(name: String, value: Variant, info: Dictionary, scene_root: Node) -> String:
	var type := typeof(value)
	if type == TYPE_OBJECT:
		if not is_instance_valid(value):
			return "%s=null" % name
		if value is Resource:
			var resource: Resource = value
			if is_file_resource(resource):
				return "%s: %s" % [name, resource.resource_path]
			return "%s: %s%s" % [name, type_name(resource), " \"%s\"" % resource.resource_name if resource.resource_name != "" else ""]
		if value is Node:
			return "%s: node(%s)" % [name, str(_object_to_json(value, scene_root, 0)["node"])]
		return "%s: %s" % [name, type_name(value)]
	if type == TYPE_ARRAY or type == TYPE_DICTIONARY or (type >= TYPE_PACKED_BYTE_ARRAY and type <= TYPE_PACKED_VECTOR4):
		return "%s: %s" % [name, collection_words(value)]
	var shown: Variant = property_to_json(value, info, scene_root)
	var text: String
	if shown is float:
		text = String.num(shown, 6)
	elif shown is String:
		text = shown
	else:
		text = JSON.stringify(shown)
	if text.length() > BRIEF_VALUE_CHARACTERS:
		return "%s: %s of %s characters" % [name, type_string(type), count_words(text.length())]
	return "%s=%s" % [name, text]


## How many entries a collection holds, of what when they share one type,
## and the names of the first of them when each has one (a dictionary's
## keys; an item's resource or node name, its "name" entry, or the text
## itself): `9 × Animation (Idle, Walk, Run, Jump, Fall and 4 more)`.
static func collection_words(value: Variant) -> String:
	var type := typeof(value)
	var count: int = value.size()
	var kind := ""
	var names := PackedStringArray()
	if type == TYPE_DICTIONARY:
		var entries: Dictionary = value
		kind = _shared_kind(entries.values())
		for key in entries.keys().slice(0, BRIEF_NAMES):
			names.append(str(key) if (key is String or key is StringName) else var_to_str(key))
	elif type == TYPE_ARRAY:
		var items: Array = value
		kind = _shared_kind(items)
		for item in items.slice(0, BRIEF_NAMES):
			var named := _item_name(item)
			if named == "":
				names.clear()
				break
			names.append(named)
	else:
		kind = type_string(type).trim_prefix("Packed").trim_suffix("Array")
		if type == TYPE_PACKED_STRING_ARRAY:
			for i in mini(count, BRIEF_NAMES):
				names.append(value[i])
	var words := "%s × %s" % [count_words(count), kind] if kind != "" else "%s entries" % count_words(count)
	if not names.is_empty():
		words += " (%s%s)" % [", ".join(names), " and %s more" % count_words(count - names.size()) if count > names.size() else ""]
	return words


## The type every item shares (its class, for objects), else "".
static func _shared_kind(items: Array) -> String:
	var kind := ""
	for item in items:
		var own := type_string(typeof(item))
		if typeof(item) == TYPE_OBJECT and is_instance_valid(item):
			own = type_name(item)
		if kind == "":
			kind = own
		elif kind != own:
			return ""
	return kind


static func _item_name(item: Variant) -> String:
	if item is String or item is StringName:
		return str(item)
	if typeof(item) == TYPE_OBJECT and is_instance_valid(item):
		if item is Resource:
			return (item as Resource).resource_name
		if item is Node:
			return str((item as Node).name)
	if item is Dictionary and (item as Dictionary).get("name") is String:
		return (item as Dictionary)["name"]
	return ""


## A whole number with thousands separated: 17,668.
static func count_words(number: int) -> String:
	var digits := str(absi(number))
	var out := ""
	while digits.length() > 3:
		out = "," + digits.right(3) + out
		digits = digits.left(digits.length() - 3)
	return ("-" if number < 0 else "") + digits + out


## An empty object slot and a default of nothing are the same.
static func same(a: Variant, b: Variant) -> bool:
	if _is_nothing(a) and _is_nothing(b):
		return true
	if typeof(a) != typeof(b):
		return false
	if typeof(a) == TYPE_FLOAT:
		return is_equal_approx(a, b)
	return a == b


static func _is_nothing(value: Variant) -> bool:
	return typeof(value) == TYPE_NIL or (typeof(value) == TYPE_OBJECT and not is_instance_valid(value))


# --- JSON to Godot -----------------------------------------------------------

## Describes the property at `path` on `object`, following sub-resource paths
## such as "mesh:size". Returns {"info": Dictionary} or an error value.
static func resolve_property(object: Object, path: String) -> Variant:
	var parts := path.split(":")
	var info := property_info(object, parts[0])
	if info.is_empty():
		return error("unknown_property", "%s has no property '%s'.%s" % [
			type_name(object), parts[0], suggest(parts[0], property_names(object))])
	if parts.size() == 1:
		return {"info": info}
	var owner: Variant = object
	for i in parts.size() - 1:
		var next: Variant = owner.get(parts[i]) if owner is Object else null
		if next is Object:
			owner = next
		else:
			owner = null
			break
	if owner is Object:
		var leaf := property_info(owner, parts[-1])
		if leaf.is_empty():
			return error("unknown_property", "%s has no property '%s'.%s" % [
				type_name(owner), parts[-1], suggest(parts[-1], property_names(owner))])
		return {"info": leaf}
	var current: Variant = object.get_indexed(NodePath(path))
	if current == null:
		return error("unknown_property", "Could not follow '%s' on %s." % [path, type_name(object)])
	return {"info": {"name": path, "type": typeof(current), "hint": PROPERTY_HINT_NONE, "hint_string": "", "usage": PROPERTY_USAGE_DEFAULT}}


## The property path a property name an agent sends is read by, such as
## "velocity", "mesh:size" or "libraries/". The leading colon keeps the name
## whole: read as a node path, a name ending in "/" (an AnimationPlayer's
## default library) loses the slash and names another property.
static func property_path(name: String) -> NodePath:
	return NodePath(":" + name)


static func property_info(object: Object, name: String) -> Dictionary:
	for info in object.get_property_list():
		if info["name"] == name and not (int(info["usage"]) & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_SUBGROUP)):
			return info
	return {}


## Every property a running node can be read by: what the inspector shows,
## and what only a running game has, such as velocity and global_position.
static func property_names(object: Object) -> PackedStringArray:
	var names := PackedStringArray()
	for info in object.get_property_list():
		if not (int(info["usage"]) & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_SUBGROUP)):
			names.append(info["name"])
	return names


## Up to five close matches, formatted for an error message.
static func suggest(name: String, candidates: PackedStringArray) -> String:
	var scored := []
	var lower := name.to_lower()
	for candidate in candidates:
		var score := lower.similarity(candidate.to_lower())
		if candidate.to_lower().contains(lower) or lower.contains(candidate.to_lower()):
			score += 0.5
		if score > 0.35:
			scored.append([score, candidate])
	if scored.is_empty():
		return ""
	scored.sort_custom(func(a, b): return a[0] > b[0])
	var names := PackedStringArray()
	for i in mini(5, scored.size()):
		names.append(scored[i][1])
	return " Did you mean: %s?" % ", ".join(names)


## Converts `value` to what the property described by `info` holds.
## Returns the converted value or an error value.
static func from_json(value: Variant, info: Dictionary, scene_root: Node = null) -> Variant:
	var type: int = info.get("type", TYPE_NIL)
	var label := str(info.get("name", "value"))
	if value == null:
		if type == TYPE_OBJECT or type == TYPE_NIL:
			return null
		return error("bad_value", "%s cannot be null." % label)
	match type:
		TYPE_NIL:
			return untyped(value)
		TYPE_BOOL:
			if value is bool:
				return value
			if value is float or value is int:
				return value != 0
			if value is String and value.to_lower() in ["true", "false"]:
				return value.to_lower() == "true"
			return _expected(label, "true or false", value)
		TYPE_INT:
			return _to_int(value, info)
		TYPE_FLOAT:
			if value is float or value is int:
				return float(value)
			if value is String and value.strip_edges().is_valid_float():
				return value.strip_edges().to_float()
			return _expected(label, "a number", value)
		TYPE_STRING:
			if value is String:
				return value
			if value is float or value is int or value is bool:
				return str(value)
			return JSON.stringify(value)
		TYPE_STRING_NAME:
			return StringName(str(value))
		TYPE_NODE_PATH:
			if value is Dictionary and value.has("node"):
				return NodePath(str(value["node"]))
			return NodePath(str(value))
		TYPE_COLOR:
			return _to_color(value, label)
		TYPE_OBJECT:
			return _to_object(value, info, scene_root)
		TYPE_ARRAY:
			return _to_array(value, info, scene_root)
		TYPE_DICTIONARY:
			if value is Dictionary:
				return untyped(value)
			if value is String:
				var parsed: Variant = parse_literal(value)
				if parsed is Dictionary:
					return parsed
			return _expected(label, "an object", value)
	return _to_builtin(value, type, label)


## Converts JSON with no declared type: Godot literals inside strings are read,
## everything else is kept.
static func untyped(value: Variant) -> Variant:
	if value is String:
		var text: String = value.strip_edges()
		var constructor := RegEx.create_from_string("^[A-Z][A-Za-z0-9]*\\(")
		if constructor.search(text) != null:
			var parsed: Variant = parse_literal(text)
			if not is_error(parsed):
				return parsed
		return value
	if value is Array:
		var out := []
		for item in value:
			out.append(untyped(item))
		return out
	if value is Dictionary:
		var out := {}
		for key in value:
			out[key] = untyped(value[key])
		return out
	return value


## Reads a Godot literal such as "Vector2(1, 2)". Returns the value or an error value.
static func parse_literal(text: String) -> Variant:
	var source := text.strip_edges()
	for unsafe in _UNSAFE_LITERALS:
		if source.contains(unsafe):
			return error("unsafe_value",
				"Values may not create objects (%s…). Pass a res:// path, or {\"type\": ..., \"properties\": {...}} for a new resource." % unsafe)
	var parsed: Variant = str_to_var(source)
	if parsed == null and source != "null":
		return error("bad_value", "Could not read '%s' as a Godot value. Examples: Vector2(1, 2), Color(1, 0, 0), [1, 2]." % source)
	return parsed


static func _expected(label: String, what: String, value: Variant) -> Dictionary:
	return error("bad_value", "%s takes %s; got %s." % [label, what, JSON.stringify(value)])


static func _to_int(value: Variant, info: Dictionary) -> Variant:
	var label := str(info.get("name", "value"))
	var hint: int = info.get("hint", PROPERTY_HINT_NONE)
	var hint_string: String = info.get("hint_string", "")
	if value is bool:
		return int(value)
	if value is int:
		return value
	if value is float:
		if value != floorf(value):
			return _expected(label, "a whole number", value)
		return int(value)
	if value is Array and hint in [PROPERTY_HINT_LAYERS_2D_PHYSICS, PROPERTY_HINT_LAYERS_2D_RENDER, PROPERTY_HINT_LAYERS_2D_NAVIGATION,
			PROPERTY_HINT_LAYERS_3D_PHYSICS, PROPERTY_HINT_LAYERS_3D_RENDER, PROPERTY_HINT_LAYERS_3D_NAVIGATION, PROPERTY_HINT_LAYERS_AVOIDANCE]:
		var bits := 0
		for layer in value:
			if not (layer is float or layer is int) or int(layer) < 1 or int(layer) > 32:
				return _expected(label, "layer numbers from 1 to 32", value)
			bits |= 1 << (int(layer) - 1)
		return bits
	if value is String:
		var text: String = value.strip_edges()
		if text.is_valid_int():
			return text.to_int()
		if hint == PROPERTY_HINT_ENUM or hint == PROPERTY_HINT_ENUM_SUGGESTION:
			return _enum_value(text, hint_string, label)
		if hint == PROPERTY_HINT_FLAGS:
			var bits := 0
			for part in text.replace("|", ",").split(","):
				var bit: Variant = _enum_value(part.strip_edges(), hint_string, label, true)
				if is_error(bit):
					return bit
				bits |= int(bit)
			return bits
	return _expected(label, "a whole number" + (" or one of: " + _enum_names(hint_string) if hint == PROPERTY_HINT_ENUM else ""), value)


static func _normalize_name(name: String) -> String:
	return name.to_lower().replace(" ", "").replace("_", "")


static func _enum_entries(hint_string: String, flags: bool) -> Array:
	var entries := []
	var next_value := 0
	var bit := 1
	for item in hint_string.split(","):
		var name := item
		var entry_value: int
		if item.contains(":"):
			name = item.get_slice(":", 0)
			entry_value = item.get_slice(":", 1).to_int()
		else:
			entry_value = bit if flags else next_value
		entries.append([name.strip_edges(), entry_value])
		next_value = entry_value + 1
		bit = entry_value << 1 if flags else bit
	return entries


static func _enum_names(hint_string: String) -> String:
	var names := PackedStringArray()
	for entry in _enum_entries(hint_string, false):
		names.append(entry[0])
	return ", ".join(names)


static func _enum_value(text: String, hint_string: String, label: String, flags: bool = false) -> Variant:
	var wanted := _normalize_name(text)
	for entry in _enum_entries(hint_string, flags):
		if _normalize_name(entry[0]) == wanted:
			return entry[1]
	return error("bad_value", "%s has no option '%s'. Options: %s." % [label, text, _enum_names(hint_string)])


static func _to_color(value: Variant, label: String) -> Variant:
	if value is Color:
		return value
	if value is String:
		var text: String = value.strip_edges()
		if text.begins_with("Color("):
			var parsed: Variant = parse_literal(text)
			if is_error(parsed):
				return parsed
			return parsed if parsed is Color else _expected(label, "a colour", value)
		var missing := Color(-1, -1, -1, -1)
		var color := Color.from_string(text, missing)
		if color == missing:
			return _expected(label, "a colour such as \"#ff8800\", \"red\" or \"Color(1, 0.5, 0)\"", value)
		return color
	if value is Array and (value.size() == 3 or value.size() == 4):
		var channels := []
		var scale := 1.0
		for channel in value:
			if not (channel is float or channel is int):
				return _expected(label, "a colour", value)
			if float(channel) > 1.0:
				scale = 255.0
			channels.append(float(channel))
		if channels.size() == 3:
			channels.append(scale)
		return Color(channels[0] / scale, channels[1] / scale, channels[2] / scale, channels[3] / scale)
	if value is Dictionary and value.has("r") and value.has("g") and value.has("b"):
		return Color(float(value["r"]), float(value["g"]), float(value["b"]), float(value.get("a", 1.0)))
	return _expected(label, "a colour", value)


static func _component_count(type: int) -> int:
	match type:
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return 2
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return 3
		TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_QUATERNION, TYPE_PLANE, TYPE_RECT2, TYPE_RECT2I:
			return 4
		TYPE_AABB:
			return 6
	return 0


static func _from_components(c: Array, type: int) -> Variant:
	match type:
		TYPE_VECTOR2:
			return Vector2(c[0], c[1])
		TYPE_VECTOR2I:
			return Vector2i(int(c[0]), int(c[1]))
		TYPE_VECTOR3:
			return Vector3(c[0], c[1], c[2])
		TYPE_VECTOR3I:
			return Vector3i(int(c[0]), int(c[1]), int(c[2]))
		TYPE_VECTOR4:
			return Vector4(c[0], c[1], c[2], c[3])
		TYPE_VECTOR4I:
			return Vector4i(int(c[0]), int(c[1]), int(c[2]), int(c[3]))
		TYPE_QUATERNION:
			return Quaternion(c[0], c[1], c[2], c[3])
		TYPE_PLANE:
			return Plane(c[0], c[1], c[2], c[3])
		TYPE_RECT2:
			return Rect2(c[0], c[1], c[2], c[3])
		TYPE_RECT2I:
			return Rect2i(int(c[0]), int(c[1]), int(c[2]), int(c[3]))
		TYPE_AABB:
			return AABB(Vector3(c[0], c[1], c[2]), Vector3(c[3], c[4], c[5]))
	return null


static func _packed_element_type(type: int) -> int:
	match type:
		TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY:
			return TYPE_INT
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY:
			return TYPE_FLOAT
		TYPE_PACKED_STRING_ARRAY:
			return TYPE_STRING
		TYPE_PACKED_VECTOR2_ARRAY:
			return TYPE_VECTOR2
		TYPE_PACKED_VECTOR3_ARRAY:
			return TYPE_VECTOR3
		TYPE_PACKED_COLOR_ARRAY:
			return TYPE_COLOR
		TYPE_PACKED_VECTOR4:
			return TYPE_VECTOR4
	return TYPE_NIL


static func _to_builtin(value: Variant, type: int, label: String) -> Variant:
	var wanted := type_string(type)
	if typeof(value) == type:
		return value
	if value is String:
		var parsed: Variant = parse_literal(value)
		if is_error(parsed):
			return parsed
		if typeof(parsed) == type:
			return parsed
		if parsed is Array:
			value = parsed
		elif _component_count(type) > 0 and _component_count(typeof(parsed)) == _component_count(type):
			return type_convert(parsed, type)
		else:
			return _expected(label, "a %s" % wanted, value)

	var element_type := _packed_element_type(type)
	if value is Array and element_type != TYPE_NIL:
		var items := []
		for item in value:
			var converted: Variant = from_json(item, {"name": label + " item", "type": element_type})
			if is_error(converted):
				return converted
			items.append(converted)
		return type_convert(items, type)

	var count := _component_count(type)
	if count > 0:
		if value is float or value is int:
			if type in [TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_VECTOR4, TYPE_VECTOR4I]:
				var splat := []
				splat.resize(count)
				splat.fill(float(value))
				return _from_components(splat, type)
		if value is Array and value.size() == count:
			for component in value:
				if not (component is float or component is int):
					return _expected(label, "a %s with %d numbers" % [wanted, count], value)
			return _from_components(value, type)
		if value is Dictionary:
			var keys := ["x", "y", "z", "w"].slice(0, mini(count, 4))
			if type in [TYPE_RECT2, TYPE_RECT2I] and value.has("position") and value.has("size"):
				var position: Variant = from_json(value["position"], {"name": label, "type": TYPE_VECTOR2})
				var size: Variant = from_json(value["size"], {"name": label, "type": TYPE_VECTOR2})
				if is_error(position) or is_error(size):
					return _expected(label, "a %s" % wanted, value)
				return type_convert(Rect2(position, size), type)
			var components := []
			for key in keys:
				if not value.has(key):
					return _expected(label, "a %s with keys %s" % [wanted, ", ".join(keys)], value)
				components.append(float(value[key]))
			if count <= 4 and components.size() == count:
				return _from_components(components, type)
	return _expected(label, "a %s, for example %s" % [wanted, var_to_str(type_convert(null, type))], value)


static func _to_array(value: Variant, info: Dictionary, scene_root: Node) -> Variant:
	var label := str(info.get("name", "value"))
	if value is String:
		var parsed: Variant = parse_literal(value)
		if is_error(parsed):
			return parsed
		value = parsed
	if not value is Array:
		return _expected(label, "an array", value)
	var element := _array_element_info(info)
	if element.is_empty():
		return untyped(value)
	var items := []
	for item in value:
		var converted: Variant = from_json(item, element, scene_root)
		if is_error(converted):
			return converted
		items.append(converted)
	var element_type: int = element["type"]
	if element_type == TYPE_OBJECT:
		var class_hint: String = element.get("hint_string", "")
		if ClassDB.class_exists(class_hint):
			return Array(items, TYPE_OBJECT, class_hint, null)
		return items
	return Array(items, element_type, "", null)


static func _type_from_name(name: String) -> int:
	for type in TYPE_MAX:
		if type_string(type) == name:
			return type
	return -1


static func _array_element_info(info: Dictionary) -> Dictionary:
	var hint: int = info.get("hint", PROPERTY_HINT_NONE)
	var hint_string: String = info.get("hint_string", "")
	var element_name := ""
	if hint == PROPERTY_HINT_ARRAY_TYPE:
		element_name = hint_string
	elif hint == PROPERTY_HINT_TYPE_STRING and hint_string != "":
		var head := hint_string.get_slice(":", 0)
		var type := head.get_slice("/", 0).to_int()
		var sub_hint := head.get_slice("/", 1).to_int() if head.contains("/") else PROPERTY_HINT_NONE
		var sub_hint_string := hint_string.substr(hint_string.find(":") + 1) if hint_string.contains(":") else ""
		return {"name": str(info.get("name", "value")) + " item", "type": type, "hint": sub_hint, "hint_string": sub_hint_string}
	if element_name == "":
		return {}
	var builtin := _type_from_name(element_name)
	if builtin >= 0:
		return {"name": str(info.get("name", "value")) + " item", "type": builtin}
	var is_node := ClassDB.class_exists(element_name) and ClassDB.is_parent_class(element_name, "Node")
	return {
		"name": str(info.get("name", "value")) + " item",
		"type": TYPE_OBJECT,
		"hint": PROPERTY_HINT_NODE_TYPE if is_node else PROPERTY_HINT_RESOURCE_TYPE,
		"hint_string": element_name,
	}


static func _expected_classes(info: Dictionary) -> PackedStringArray:
	var hint: int = info.get("hint", PROPERTY_HINT_NONE)
	var classes := PackedStringArray()
	if hint == PROPERTY_HINT_RESOURCE_TYPE or hint == PROPERTY_HINT_NODE_TYPE:
		for name in str(info.get("hint_string", "")).split(","):
			if name.strip_edges() != "":
				classes.append(name.strip_edges())
	elif str(info.get("class_name", "")) != "":
		classes.append(str(info["class_name"]))
	return classes


static func _to_object(value: Variant, info: Dictionary, scene_root: Node) -> Variant:
	var label := str(info.get("name", "value"))
	var expected := _expected_classes(info)
	var wants_node := int(info.get("hint", 0)) == PROPERTY_HINT_NODE_TYPE
	for name in expected:
		if ClassDB.class_exists(name) and ClassDB.is_parent_class(name, "Node"):
			wants_node = true
	if value is Dictionary:
		if value.has("node"):
			return node_reference(str(value["node"]), scene_root, expected, label)
		if value.has("resource"):
			return load_resource(str(value["resource"]), expected, label)
		if value.has("type"):
			var properties: Variant = value.get("properties", {})
			if not properties is Dictionary:
				return _expected(label + " properties", "an object", properties)
			return new_resource(str(value["type"]), properties, expected, scene_root, label)
		return _expected(label, "a res:// path, {\"node\": path} or {\"type\": ..., \"properties\": {...}}", value)
	if value is String:
		var text: String = value.strip_edges()
		if text == "":
			return null
		if wants_node:
			return node_reference(text, scene_root, expected, label)
		if text.begins_with("res://") or text.begins_with("uid://") or text.contains("/") or text.contains("."):
			return load_resource(text, expected, label)
		return new_resource(text, {}, expected, scene_root, label)
	return _expected(label, "a res:// path or {\"type\": ..., \"properties\": {...}}", value)


static func matches_classes(object: Object, expected: PackedStringArray) -> bool:
	if expected.is_empty():
		return true
	for name in expected:
		if object.is_class(name):
			return true
		var script: Script = object.get_script()
		while script != null:
			if global_name(script) == name:
				return true
			script = script.get_base_script()
	return false


## A node named by a path from the current scene, or from the root when the
## path starts with "/".
static func node_reference(path: String, scene_root: Node, expected: PackedStringArray, label: String) -> Variant:
	var node: Node = null
	if path.begins_with("/"):
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null:
			node = tree.root.get_node_or_null(NodePath(path))
	elif scene_root == null:
		return error("bad_value", "%s refers to a node, but there is no scene to find it in. Give a path from the root, such as \"/root/Main/Player\"." % label)
	else:
		node = scene_root if path in [".", "", str(scene_root.name)] else scene_root.get_node_or_null(NodePath(path))
	if node == null:
		return error("not_found", "%s: no node at '%s'." % [label, path])
	if not matches_classes(node, expected):
		return error("bad_value", "%s takes a %s; '%s' is a %s." % [label, " or ".join(expected), path, type_name(node)])
	return node


## A clean res:// path inside the project, or an error value. user://, the
## .godot data folder and anything climbing out of the project are refused.
static func project_path(input: String) -> Variant:
	var path := input.strip_edges().replace("\\", "/")
	if path == "":
		return error("bad_path", "A path is required.")
	if path.begins_with("uid://"):
		var resolved := uid_path(path)
		if resolved == "" or resolved.begins_with("uid://"):
			return error("not_found", "No file has the UID %s." % path)
		path = resolved
	if path.begins_with("user://"):
		return error("outside_project", "%s is in the user data folder, not the project. Use a res:// path." % input)
	if not path.begins_with("res://"):
		if path.is_absolute_path():
			var local := ProjectSettings.localize_path(path)
			if not local.begins_with("res://"):
				return error("outside_project", "%s is outside the project folder %s." % [input, ProjectSettings.globalize_path("res://")])
			path = local
		else:
			path = "res://" + path.trim_prefix("./")
	var relative := path.substr("res://".length())
	for part in relative.split("/"):
		if part == "..":
			return error("outside_project", "%s climbs out of the project with '..'." % input)
	path = ("res://" + relative).simplify_path()
	if path == "res://.godot" or path.begins_with("res://.godot/"):
		return error("outside_project", "%s is inside Godot's own .godot data folder." % input)
	return path


static func load_resource(path: String, expected: PackedStringArray, label: String) -> Variant:
	var resolved: Variant = project_path(path)
	if is_error(resolved):
		return resolved
	if not ResourceLoader.exists(resolved):
		return error("not_found", "%s: there is no file at %s." % [label, resolved])
	var resource := ResourceLoader.load(resolved)
	if resource == null:
		return error("load_failed", "%s: Godot could not load %s. The game's log says why." % [label, resolved])
	if not matches_classes(resource, expected):
		return error("bad_value", "%s takes a %s; %s is a %s." % [label, " or ".join(expected), resolved, type_name(resource)])
	return resource


## Path of the project script that declares `class_name`, or "".
static func global_class_path(name: String) -> String:
	for entry in ProjectSettings.get_global_class_list():
		if str(entry["class"]) == name:
			return str(entry["path"])
	return ""


## Engine classes deriving from `base` that a game can create (abstract
## classes and the editor's own classes are left out).
static func game_classes(base: String) -> PackedStringArray:
	var out := PackedStringArray()
	for name in ClassDB.get_inheriters_from_class(base):
		if not ClassDB.can_instantiate(name) or not ClassDB.is_class_enabled(name):
			continue
		if (ClassDB.has_method(&"class_get_api_type") and int(ClassDB.call(&"class_get_api_type", name)) in [1, 3]):
			continue
		out.append(name)
	return out


static func global_class_names() -> PackedStringArray:
	var names := PackedStringArray()
	for entry in ProjectSettings.get_global_class_list():
		names.append(str(entry["class"]))
	return names


## A new resource of a built-in or project class, with properties set.
static func new_resource(type: String, properties: Dictionary, expected: PackedStringArray, scene_root: Node, label: String) -> Variant:
	var resource: Resource
	if ClassDB.class_exists(type):
		if not ClassDB.is_parent_class(type, "Resource"):
			return error("bad_value", "%s: %s is not a resource type." % [label, type])
		if ClassDB.is_parent_class(type, "Script"):
			return error("bad_value", "%s: scripts come from files. Pass a script's res:// path." % label)
		if not ClassDB.can_instantiate(type):
			var options := PackedStringArray()
			for inheriter in game_classes(type):
				if ClassDB.can_instantiate(inheriter):
					options.append(inheriter)
			return error("bad_value", "%s: %s is abstract and cannot be created. Use one of: %s." % [label, type, ", ".join(options.slice(0, 12))])
		resource = ClassDB.instantiate(type)
	else:
		var script_path := global_class_path(type)
		if script_path == "":
			var candidates := global_class_names()
			candidates.append_array(game_classes("Resource"))
			return error("unknown_type", "%s: there is no resource type named '%s'.%s" % [label, type, suggest(type, candidates)])
		var script: Script = load(script_path)
		if script == null or not ClassDB.is_parent_class(script.get_instance_base_type(), "Resource"):
			return error("bad_value", "%s: %s is not a resource class." % [label, type])
		resource = script.new()
	if not matches_classes(resource, expected):
		return error("bad_value", "%s takes a %s, not a %s." % [label, " or ".join(expected), type])
	var applied: Variant = apply_properties(resource, properties, scene_root)
	if is_error(applied):
		return applied
	return resource


## Sets properties on an object nothing else holds yet.
static func apply_properties(object: Object, properties: Dictionary, scene_root: Node) -> Variant:
	for key in properties:
		var resolved: Variant = resolve_property(object, str(key))
		if is_error(resolved):
			return resolved
		var converted: Variant = from_json(properties[key], resolved["info"], scene_root)
		if is_error(converted):
			return converted
		object.set_indexed(NodePath(str(key)), converted)
	return OK


# --- What Godot 4.3 and 4.4 lack ------------------------------------------------

## An argument not given. Godot before 4.5 has no variadic functions, so a
## handler for any signal takes ten arguments, each defaulting to this, and
## `given` keeps the ones that came.
const UNSET := &"_flockbay_argument_not_given"


static func given(arguments: Array) -> Array:
	return arguments.filter(func(argument: Variant) -> bool: return not (argument is StringName and argument == UNSET))


## Logger's error types (Godot 4.5), by value.
const ERROR_TYPE_WARNING := 1
const ERROR_TYPE_SCRIPT := 2


## A Logger that hands what Godot logs to `to.log_error` and `to.log_message`
## (Logger's own arguments), or null where there is no Logger, before Godot
## 4.5. A script can extend Logger only where it exists, so this one is
## compiled from source there, once.
const LOG_FORWARDER := "extends Logger\n\nvar to: Object\n\n\nfunc _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:\n\tto.log_error(function, file, line, code, rationale, editor_notify, error_type, script_backtraces)\n\n\nfunc _log_message(message: String, error: bool) -> void:\n\tif to.has_method(&\"log_message\"):\n\t\tto.log_message(message, error)\n"
static var _log_forwarder: GDScript = null


static func log_forwarder(to: Object) -> Object:
	if not ClassDB.class_exists(&"Logger"):
		return null
	if _log_forwarder == null:
		var script := GDScript.new()
		script.source_code = LOG_FORWARDER
		if script.reload() != OK:
			return null
		_log_forwarder = script
	var forwarder: Object = _log_forwarder.new()
	forwarder.set(&"to", to)
	return forwarder


static func listen(forwarder: Object) -> void:
	if forwarder != null:
		OS.call(&"add_logger", forwarder)


static func stop_listening(forwarder: Object) -> void:
	if forwarder != null:
		OS.call(&"remove_logger", forwarder)


## A path that may be a `uid://`, as a `res://` path: ResourceUID.ensure_path
## from Godot 4.5, the same lookup before it. A uid the project does not know
## stays as it is.
static func uid_path(text: String) -> String:
	if ResourceUID.has_method(&"ensure_path"):
		return str(ResourceUID.call(&"ensure_path", text))
	if not text.begins_with("uid://"):
		return text
	var id := ResourceUID.text_to_id(text)
	return ResourceUID.get_id_path(id) if ResourceUID.has_id(id) else text


## A control's mouse filter as Godot applies it, inherited filters included
## (Godot 4.5); its own filter before that.
static func mouse_filter(control: Control) -> int:
	if control.has_method(&"get_mouse_filter_with_override"):
		return int(control.call(&"get_mouse_filter_with_override"))
	return control.mouse_filter


## What the engine says through `server`'s `method`, or "" on a Godot that
## does not have it (rendering method and driver from 4.4, the audio driver
## from 4.5).
static func engine_says(server: Object, method: StringName) -> String:
	return str(server.call(method)) if server.has_method(method) else ""


## TYPE_PACKED_VECTOR4_ARRAY (Godot 4.3), by value: an older Godot has no such
## type, so no value is ever of it there.
const TYPE_PACKED_VECTOR4 := 38


## Viewport.gui_get_hovered_control (Godot 4.3): the control under the mouse;
## null before it, which knows none.
static func hovered_control(viewport: Viewport) -> Control:
	return viewport.call(&"gui_get_hovered_control") as Control if viewport.has_method(&"gui_get_hovered_control") else null


## CanvasItem.get_canvas_layer_node (Godot 4.3); before it, the CanvasLayer the
## item is drawn under, found by walking up to its viewport.
static func canvas_layer_node(item: CanvasItem) -> CanvasLayer:
	if item.has_method(&"get_canvas_layer_node"):
		return item.call(&"get_canvas_layer_node") as CanvasLayer
	var at: Node = item.get_parent()
	while at != null and not (at is CanvasLayer) and not (at is Viewport):
		at = at.get_parent()
	return at as CanvasLayer


## Script.get_global_name (Godot 4.3); before it, the project's own list of
## global classes.
static func global_name(script: Script) -> String:
	if script.has_method(&"get_global_name"):
		return str(script.call(&"get_global_name"))
	for entry in ProjectSettings.get_global_class_list():
		if str(entry.get("path", "")) == script.resource_path:
			return str(entry.get("class", ""))
	return ""


## ClassDB.class_get_property_default_value (Godot 4.3); null before it.
static func property_default(named: StringName, property: StringName) -> Variant:
	return ClassDB.call(&"class_get_property_default_value", named, property) if ClassDB.has_method(&"class_get_property_default_value") else null
