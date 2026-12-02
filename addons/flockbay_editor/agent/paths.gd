@tool
extends RefCounted
## Keeps every path an agent reads or writes inside the project.
##
## Accepts res:// paths, uid:// paths, paths relative to the project root,
## and absolute paths that point inside the project. Anything that resolves
## outside the project, into user://, or into the project's .godot data folder
## is refused.

const FbUtil := preload("util.gd")
const FbCompat := preload("../editor_compat.gd")


## A clean res:// path, or a failure.
static func to_project_path(input: String, extensions: PackedStringArray = PackedStringArray()) -> Variant:
	var path := input.strip_edges().replace("\\", "/")
	if path == "":
		return FbUtil.error("bad_path", "A path is required.")
	if path.begins_with("uid://"):
		var resolved := FbCompat.uid_path(path)
		if resolved == "" or resolved.begins_with("uid://"):
			return FbUtil.error("not_found", "No file has the UID %s." % path)
		path = resolved
	if path.begins_with("user://"):
		return FbUtil.error("outside_project", "%s is in the user data folder, not the project. Use a res:// path." % input)
	if not path.begins_with("res://"):
		if path.is_absolute_path():
			var local := _localize(path)
			if not local.begins_with("res://"):
				return FbUtil.error("outside_project", "%s is outside the project folder %s." % [input, ProjectSettings.globalize_path("res://")])
			path = local
		else:
			path = "res://" + path.trim_prefix("./")

	var relative := path.substr("res://".length())
	for part in relative.split("/"):
		if part == "..":
			return FbUtil.error("outside_project", "%s climbs out of the project with '..'." % input)
	path = ("res://" + relative).simplify_path()
	if path == "res://.godot" or path.begins_with("res://.godot/"):
		return FbUtil.error("outside_project", "%s is inside Godot's own .godot data folder." % input)
	if not extensions.is_empty() and not path.get_extension().to_lower() in extensions:
		var endings := PackedStringArray()
		for extension in extensions:
			endings.append("." + extension)
		return FbUtil.error("bad_path", "%s must end in %s." % [input, " or ".join(endings)])
	return path


## An absolute path as a res:// one when it is inside the project, else as
## given. A `//?/` long-path prefix is the same path without it, and Windows
## names the project's folder in any case, as an agent's own file tools may.
static func _localize(path: String) -> String:
	var plain := path.trim_prefix("//?/")
	var local := ProjectSettings.localize_path(plain)
	if local.begins_with("res://") or OS.get_name() != "Windows":
		return local
	var folder := ProjectSettings.globalize_path("res://").trim_suffix("/")
	if plain.length() < folder.length() or plain.substr(0, folder.length()).to_lower() != folder.to_lower():
		return local
	var rest := plain.substr(folder.length())
	if rest != "" and not rest.begins_with("/"):
		return local
	return "res://" + rest.trim_prefix("/")


## Makes sure the folder for a new file exists. True when it had to be made.
static func ensure_parent_dir(res_path: String) -> bool:
	var dir := res_path.get_base_dir()
	if DirAccess.dir_exists_absolute(dir):
		return false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	return true
