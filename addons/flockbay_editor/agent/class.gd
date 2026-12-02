@tool
extends RefCounted
## Godot's API as the bundled engine has it, read from ClassDB in the app's
## editor, so an agent looks a class up instead of guessing a method name and
## learning from a parse error. `editor.class.describe {name, member?}`
## answers a class: its inheritance chain, its own properties (type and
## default), methods (full signature; static, virtual, const), signals (their
## arguments), enums and constants, and the docs page for this Godot version.
## The project's own `class_name` scripts answer the same way, through the
## script's reflection, with the engine class they extend after them. With
## `member`, the one entry, found on the class or the nearest class it
## inherits from. `editor.class.find {query}` answers the classes and members
## whose names hold the query, ignoring case, underscores and spaces.
##
## An editor-only class (EditorPlugin and the rest) is marked as such: it
## exists in the editor, not in a running game.

const TOPIC := "class"

const FbUtil := preload("util.gd")
const FbCompat := preload("../editor_compat.gd")

## The most matches a find answers with.
const FIND_LIMIT := 50
const DOCS_URL := "https://docs.godotengine.org/en/%d.%d/classes/class_%s.html"

var _host: EditorPlugin
## Every engine class's members by squashed name, made on the first find:
## [squashed, class, member, kind].
var _member_index: Array = []


func _init(host: EditorPlugin) -> void:
	_host = host


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"describe":
			return describe(params)
		"find":
			return find(params)
	return FbUtil.error("unknown_method", "The editor's class reference answers describe and find, not '%s'." % verb)


## One class, whole, or one of its members.
func describe(params: Dictionary) -> Variant:
	var name := str(params.get("name", "")).strip_edges()
	if name.is_empty():
		return FbUtil.error("bad_request", "Pass name: a class, such as CharacterBody3D, or one of the game's class_name scripts.")
	var member := str(params.get("member", "")).strip_edges()
	var script := _script_class(name)
	if script != null:
		return _describe_script(name, script, member)
	if not ClassDB.class_exists(name):
		return FbUtil.error("class_not_found", "Godot %s has no class %s, and this game declares none with class_name.%s Search with flockbay_class {\"query\": \"%s\"}." % [
			_version_words(), name, _near_words(name), name.to_lower()])
	var chain := _engine_chain(name)
	if not member.is_empty():
		for owner in chain:
			var entry: Variant = _engine_member(owner, member)
			if entry != null:
				var found := {"class": name, "kind": _class_kind(name), "inherits": chain.slice(1), "member": entry, "docs": _docs(owner)}
				if owner != name:
					found["member_from"] = owner
				return found
		return FbUtil.error("member_not_found", "%s has no method, property, signal, constant or enum %s, nor does any class it inherits from (%s).%s" % [
			name, member, ", ".join(chain.slice(1)), _near_member_words(chain, member)])
	return {
		"class": name,
		"kind": _class_kind(name),
		"inherits": chain.slice(1),
		"properties": _engine_properties(name),
		"methods": _engine_methods(name),
		"signals": _engine_signals(name),
		"enums": _engine_enums(name),
		"constants": _engine_constants(name),
		"docs": _docs(name),
	}


## The classes and members whose names hold the query, best first: exact,
## then starting with it, then holding it; classes before members.
func find(params: Dictionary) -> Variant:
	var query := str(params.get("query", "")).strip_edges()
	var wanted := _squash(query)
	if wanted.length() < 2:
		return FbUtil.error("bad_request", "Pass query: two or more letters of a class or member name, such as raycast or move_and_slide.")
	var matches := []
	for name in ClassDB.get_class_list():
		var rank := _rank(_squash(name), wanted)
		if rank >= 0:
			matches.append([rank, 0, str(name), "", _class_kind(name)])
	for entry in _script_classes():
		var rank := _rank(_squash(str(entry["class"])), wanted)
		if rank >= 0:
			matches.append([rank, 0, str(entry["class"]), "", "script"])
	if _member_index.is_empty():
		_member_index = _engine_member_index()
	for entry in _member_index:
		var rank := _rank(entry[0], wanted)
		if rank >= 0:
			matches.append([rank, 1, entry[1], entry[2], entry[3]])
	for entry in _script_classes():
		var script := load(str(entry["path"])) as Script
		if script == null:
			continue
		for member in _script_member_names(script):
			var rank := _rank(_squash(member[0]), wanted)
			if rank >= 0:
				matches.append([rank, 1, str(entry["class"]), member[0], member[1]])
	matches.sort_custom(func(a: Array, b: Array) -> bool:
		if a[0] != b[0]:
			return a[0] < b[0]
		if a[1] != b[1]:
			return a[1] < b[1]
		if str(a[2]).length() != str(b[2]).length():
			return str(a[2]).length() < str(b[2]).length()
		return str(a[2]) + str(a[3]) < str(b[2]) + str(b[3]))
	var shown := []
	for match_entry in matches.slice(0, FIND_LIMIT):
		if str(match_entry[3]).is_empty():
			shown.append({"class": match_entry[2], "kind": match_entry[4]})
		else:
			shown.append({"class": match_entry[2], "member": match_entry[3], "kind": match_entry[4]})
	return {"query": query, "matches": shown, "total": matches.size(), "godot": _version_words()}


# --- engine classes -----------------------------------------------------------

func _engine_chain(name: String) -> PackedStringArray:
	var chain := PackedStringArray([name])
	var parent := str(ClassDB.get_parent_class(name))
	while not parent.is_empty():
		chain.append(parent)
		parent = str(ClassDB.get_parent_class(parent))
	return chain


static func _class_kind(name: String) -> String:
	return "editor" if FbCompat.class_api_type(name) == FbCompat.API_EDITOR else "engine"


func _engine_properties(name: String) -> Array:
	var out := []
	for info in ClassDB.class_get_property_list(name, true):
		if _is_heading(info):
			continue
		var property := str(info["name"])
		var entry := {"name": property, "type": _property_type(name, info)}
		var default_value: Variant = FbCompat.property_default(name, property)
		if default_value != null:
			entry["default"] = _default_words(default_value, entry["type"])
		out.append(entry)
	return out


func _engine_methods(name: String) -> Array:
	var out := []
	for info in ClassDB.class_get_method_list(name, true):
		if _is_internal_method(info):
			continue
		out.append(_method_entry(info))
	return out


func _engine_signals(name: String) -> Array:
	var out := []
	for info in ClassDB.class_get_signal_list(name, true):
		out.append(_signal_entry(info))
	return out


func _engine_enums(name: String) -> Array:
	var out := []
	for enum_name in ClassDB.class_get_enum_list(name, true):
		var values := {}
		for constant in ClassDB.class_get_enum_constants(name, enum_name, true):
			values[constant] = ClassDB.class_get_integer_constant(name, constant)
		out.append({"name": "%s.%s" % [name, enum_name], "values": values})
	return out


## The constants that belong to no enum.
func _engine_constants(name: String) -> Dictionary:
	var out := {}
	for constant in ClassDB.class_get_integer_constant_list(name, true):
		if str(ClassDB.class_get_integer_constant_enum(name, constant, true)).is_empty():
			out[constant] = ClassDB.class_get_integer_constant(name, constant)
	return out


## One member of one class, own only: a method, property, signal, constant
## or enum, or null.
func _engine_member(name: String, member: String) -> Variant:
	# The method list, not class_has_method, which leaves virtual methods out.
	for info in ClassDB.class_get_method_list(name, true):
		if str(info["name"]) == member:
			var entry := _method_entry(info)
			entry["kind"] = "method"
			return entry
	for info in ClassDB.class_get_property_list(name, true):
		if str(info["name"]) == member and not _is_heading(info):
			var entry := {"kind": "property", "name": member, "type": _property_type(name, info)}
			var default_value: Variant = FbCompat.property_default(name, member)
			if default_value != null:
				entry["default"] = _default_words(default_value, entry["type"])
			var setter := FbCompat.property_setter(name, member)
			var getter := FbCompat.property_getter(name, member)
			if not setter.is_empty():
				entry["setter"] = setter
			if not getter.is_empty():
				entry["getter"] = getter
			return entry
	if ClassDB.class_has_signal(name, member):
		for info in ClassDB.class_get_signal_list(name, true):
			if str(info["name"]) == member:
				var entry := _signal_entry(info)
				entry["kind"] = "signal"
				return entry
	if ClassDB.class_has_enum(name, member, true):
		var values := {}
		for constant in ClassDB.class_get_enum_constants(name, member, true):
			values[constant] = ClassDB.class_get_integer_constant(name, constant)
		return {"kind": "enum", "name": "%s.%s" % [name, member], "values": values}
	if ClassDB.class_has_integer_constant(name, member):
		var entry := {"kind": "constant", "name": member, "value": ClassDB.class_get_integer_constant(name, member)}
		var in_enum := str(ClassDB.class_get_integer_constant_enum(name, member, true))
		if not in_enum.is_empty():
			entry["enum"] = "%s.%s" % [name, in_enum]
		return entry
	return null


## Every engine class's own members, for find.
func _engine_member_index() -> Array:
	var index := []
	for name in ClassDB.get_class_list():
		var owner := str(name)
		for info in ClassDB.class_get_method_list(owner, true):
			if not _is_internal_method(info):
				index.append([_squash(str(info["name"])), owner, str(info["name"]), "method"])
		for info in ClassDB.class_get_property_list(owner, true):
			if not _is_heading(info):
				index.append([_squash(str(info["name"])), owner, str(info["name"]), "property"])
		for info in ClassDB.class_get_signal_list(owner, true):
			index.append([_squash(str(info["name"])), owner, str(info["name"]), "signal"])
		for constant in ClassDB.class_get_integer_constant_list(owner, true):
			index.append([_squash(constant), owner, constant, "constant"])
	return index


## A property's type: an enum-typed one by its enum, read from its setter's
## argument, which names it.
func _property_type(name: String, info: Dictionary) -> String:
	var setter := FbCompat.property_setter(name, str(info["name"]))
	if not setter.is_empty() and int(info.get("type", TYPE_NIL)) == TYPE_INT:
		for method in ClassDB.class_get_method_list(name, false):
			if str(method["name"]) == setter:
				var arguments: Array = method["args"]
				if not arguments.is_empty():
					var last: Dictionary = arguments[arguments.size() - 1]
					if not str(last.get("class_name", "")).is_empty():
						return str(last["class_name"])
				break
	return _type_words(info)


# --- the game's own class_name scripts ----------------------------------------

func _script_classes() -> Array:
	return ProjectSettings.get_global_class_list()


func _script_class(name: String) -> Script:
	for entry in _script_classes():
		if str(entry["class"]) == name:
			return load(str(entry["path"])) as Script
	return null


func _describe_script(name: String, script: Script, member: String) -> Variant:
	var chain := PackedStringArray([name])
	var base := script.get_base_script()
	while base != null:
		var base_name := FbCompat.global_name(base)
		chain.append(base_name if not base_name.is_empty() else base.resource_path)
		base = base.get_base_script()
	var engine_base := str(script.get_instance_base_type())
	chain.append_array(_engine_chain(engine_base))
	var properties := []
	for info in script.get_script_property_list():
		if _is_heading(info) or (int(info.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		var entry := {"name": str(info["name"]), "type": _type_words(info)}
		var default_value: Variant = script.get_property_default_value(str(info["name"]))
		if default_value != null:
			entry["default"] = _literal(default_value)
		properties.append(entry)
	var methods := []
	for info in script.get_script_method_list():
		methods.append(_method_entry(info))
	var signals := []
	for info in script.get_script_signal_list():
		signals.append(_signal_entry(info))
	var enums := []
	var constants := {}
	var constant_map := script.get_script_constant_map()
	for constant in constant_map:
		var value: Variant = constant_map[constant]
		if value is Dictionary and (value as Dictionary).values().all(func(item: Variant) -> bool: return item is int):
			enums.append({"name": "%s.%s" % [name, constant], "values": value})
		else:
			constants[constant] = _literal(value)
	if not member.is_empty():
		for kind_and_list in [["method", methods], ["property", properties], ["signal", signals]]:
			for entry in kind_and_list[1]:
				if str(entry["name"]) == member:
					var found: Dictionary = (entry as Dictionary).duplicate()
					found["kind"] = kind_and_list[0]
					return {"class": name, "kind": "script", "path": script.resource_path, "inherits": chain.slice(1), "member": found}
		for entry in enums:
			if str(entry["name"]).ends_with("." + member):
				return {"class": name, "kind": "script", "path": script.resource_path, "inherits": chain.slice(1), "member": {"kind": "enum", "name": entry["name"], "values": entry["values"]}}
		if constants.has(member):
			return {"class": name, "kind": "script", "path": script.resource_path, "inherits": chain.slice(1), "member": {"kind": "constant", "name": member, "value": constants[member]}}
		var engine_chain := _engine_chain(engine_base)
		for owner in engine_chain:
			var entry: Variant = _engine_member(owner, member)
			if entry != null:
				return {"class": name, "kind": "script", "path": script.resource_path, "inherits": chain.slice(1), "member": entry, "member_from": owner, "docs": _docs(owner)}
		return FbUtil.error("member_not_found", "%s (%s) has no method, property, signal, constant or enum %s, nor does %s.%s" % [
			name, script.resource_path, member, ", ".join(chain.slice(1)), _near_member_words(engine_chain, member)])
	return {
		"class": name,
		"kind": "script",
		"path": script.resource_path,
		"inherits": chain.slice(1),
		"properties": properties,
		"methods": methods,
		"signals": signals,
		"enums": enums,
		"constants": constants,
		"docs": _docs(engine_base),
	}


## A script's own member names with their kinds, for find.
static func _script_member_names(script: Script) -> Array:
	var out := []
	for info in script.get_script_method_list():
		out.append([str(info["name"]), "method"])
	for info in script.get_script_property_list():
		if (int(info.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
			out.append([str(info["name"]), "property"])
	for info in script.get_script_signal_list():
		out.append([str(info["name"]), "signal"])
	for constant in script.get_script_constant_map():
		out.append([str(constant), "constant"])
	return out


# --- words ---------------------------------------------------------------------

static func _method_entry(info: Dictionary) -> Dictionary:
	var flags := int(info.get("flags", METHOD_FLAG_NORMAL))
	var arguments: Array = info.get("args", [])
	var defaults: Array = info.get("default_args", [])
	var first_default := arguments.size() - defaults.size()
	var parts := PackedStringArray()
	for i in arguments.size():
		var argument: Dictionary = arguments[i]
		var part := "%s: %s" % [str(argument.get("name", "arg%d" % i)), _type_words(argument)]
		if i >= first_default and i - first_default < defaults.size():
			part += " = %s" % _literal(defaults[i - first_default])
		parts.append(part)
	if flags & METHOD_FLAG_VARARG:
		parts.append("...")
	var returns := _type_words(info.get("return", {}))
	var signature := "%s(%s) -> %s" % [str(info["name"]), ", ".join(parts), returns]
	if flags & METHOD_FLAG_STATIC:
		signature = "static " + signature
	if flags & METHOD_FLAG_VIRTUAL:
		signature = "virtual " + signature
	if flags & METHOD_FLAG_CONST:
		signature += " const"
	var entry := {"name": str(info["name"]), "signature": signature, "returns": returns}
	if flags & METHOD_FLAG_STATIC:
		entry["static"] = true
	if flags & METHOD_FLAG_VIRTUAL:
		entry["virtual"] = true
	if flags & METHOD_FLAG_VARARG:
		entry["vararg"] = true
	return entry


static func _signal_entry(info: Dictionary) -> Dictionary:
	var parts := PackedStringArray()
	for argument in info.get("args", []):
		parts.append("%s: %s" % [str(argument.get("name", "")), _type_words(argument)])
	return {"name": str(info["name"]), "signature": "%s(%s)" % [str(info["name"]), ", ".join(parts)]}


## A type as GDScript writes it: the class or enum it names, a typed array or
## dictionary by its element types, void or Variant for a nil.
static func _type_words(info: Dictionary) -> String:
	var type := int(info.get("type", TYPE_NIL))
	var usage := int(info.get("usage", 0))
	var hint := int(info.get("hint", PROPERTY_HINT_NONE))
	var hint_string := str(info.get("hint_string", ""))
	var named := str(info.get("class_name", ""))
	if type == TYPE_NIL:
		return "Variant" if usage & PROPERTY_USAGE_NIL_IS_VARIANT else "void"
	if not named.is_empty() and (type == TYPE_OBJECT or usage & PROPERTY_USAGE_CLASS_IS_ENUM or usage & PROPERTY_USAGE_CLASS_IS_BITFIELD):
		return named
	if type == TYPE_OBJECT and hint == PROPERTY_HINT_RESOURCE_TYPE and not hint_string.is_empty():
		return hint_string
	if type == TYPE_ARRAY and hint == PROPERTY_HINT_ARRAY_TYPE and not hint_string.is_empty():
		return "Array[%s]" % hint_string
	if type == TYPE_DICTIONARY and hint == FbCompat.PROPERTY_HINT_DICTIONARY_TYPE and hint_string.contains(";"):
		return "Dictionary[%s, %s]" % [hint_string.get_slice(";", 0), hint_string.get_slice(";", 1)]
	var words := type_string(type)
	if type == TYPE_INT and hint == PROPERTY_HINT_ENUM and not hint_string.is_empty():
		words += " (one of %s)" % hint_string.replace(",", ", ")
	return words


## A default as GDScript writes it: an engine enum's value by its constant.
static func _default_words(value: Variant, type: String) -> String:
	if value is int and type.contains(".") and ClassDB.class_exists(type.get_slice(".", 0)):
		var owner := type.get_slice(".", 0)
		for constant in ClassDB.class_get_enum_constants(owner, type.get_slice(".", 1), true):
			if ClassDB.class_get_integer_constant(owner, constant) == value:
				return "%s (%d)" % [constant, value]
	return _literal(value)


static func _literal(value: Variant) -> String:
	if value is Object:
		return (value as Object).get_class() if is_instance_valid(value) else "null"
	return var_to_str(value)


static func _is_heading(info: Dictionary) -> bool:
	return (int(info.get("usage", 0)) & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP | PROPERTY_USAGE_CATEGORY)) != 0


## A method the class keeps to itself: named with an underscore and not one
## a script overrides.
static func _is_internal_method(info: Dictionary) -> bool:
	return str(info["name"]).begins_with("_") and (int(info.get("flags", 0)) & METHOD_FLAG_VIRTUAL) == 0


static func _squash(text: String) -> String:
	return text.to_lower().replace("_", "").replace(" ", "")


## 0 for the same name, 1 for one that starts with the query, 2 for one that
## holds it, -1 for none.
static func _rank(name: String, wanted: String) -> int:
	if name == wanted:
		return 0
	if name.begins_with(wanted):
		return 1
	if name.contains(wanted):
		return 2
	return -1


static func _docs(name: String) -> String:
	var version := Engine.get_version_info()
	return DOCS_URL % [int(version["major"]), int(version["minor"]), name.to_lower()]


static func _version_words() -> String:
	var version := Engine.get_version_info()
	return "%d.%d.%d" % [int(version["major"]), int(version["minor"]), int(version["patch"])]


## The class names nearest a name nobody has, as a sentence, or nothing.
func _near_words(name: String) -> String:
	var wanted := _squash(name)
	var near := []
	for candidate in ClassDB.get_class_list():
		var squashed := _squash(candidate)
		if squashed.similarity(wanted) >= 0.6 or (wanted.length() >= 4 and squashed.contains(wanted)):
			near.append([squashed.similarity(wanted), str(candidate)])
	for entry in _script_classes():
		var squashed := _squash(str(entry["class"]))
		if squashed.similarity(wanted) >= 0.6:
			near.append([squashed.similarity(wanted), str(entry["class"])])
	if near.is_empty():
		return ""
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	return " Nearest: %s." % ", ".join(near.slice(0, 5).map(func(entry: Array) -> String: return entry[1]))


## The members nearest a name nobody in the chain has, as a sentence, or nothing.
func _near_member_words(chain: PackedStringArray, member: String) -> String:
	var wanted := _squash(member)
	var near := []
	for owner in chain:
		for info in ClassDB.class_get_method_list(owner, true):
			var squashed := _squash(str(info["name"]))
			if not _is_internal_method(info) and squashed.similarity(wanted) >= 0.6:
				near.append([squashed.similarity(wanted), "%s.%s" % [owner, info["name"]]])
		for info in ClassDB.class_get_property_list(owner, true):
			var squashed := _squash(str(info["name"]))
			if not _is_heading(info) and squashed.similarity(wanted) >= 0.6:
				near.append([squashed.similarity(wanted), "%s.%s" % [owner, info["name"]]])
	if near.is_empty():
		return ""
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	return " Nearest: %s." % ", ".join(near.slice(0, 6).map(func(entry: Array) -> String: return entry[1]))
