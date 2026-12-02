@tool
extends EditorExportPlugin
## Keeps Flockbay's own files out of an export made with Godot's own Export…,
## in every editor that has the add-on enabled, the developer's own Godot and a
## headless `--export-release` included: the add-on, the app's folder
## (`.flockbay/`) and the `override.cfg` a Play writes for its run. The add-on
## already carries a `.gdignore`, which keeps Godot from listing it at all;
## this holds for a project whose filters name such files anyway.

const SKIPPED_FOLDERS: Array[String] = ["res://addons/flockbay_editor/", "res://.flockbay/"]
const SKIPPED_FILES: Array[String] = ["res://override.cfg"]


func _get_name() -> String:
	return "FlockbayExportFilter"


func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	if path in SKIPPED_FILES:
		skip()
		return
	for folder in SKIPPED_FOLDERS:
		if path.begins_with(folder):
			skip()
			return
