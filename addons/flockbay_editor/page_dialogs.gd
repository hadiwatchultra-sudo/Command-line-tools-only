@tool
extends RefCounted
## The file dialogs a page of the app asks the editor for, over the WebView's
## own IPC: `{"dialog":{"id","kind":"open"|"save","options"}}`, options as
## @tauri-apps/plugin-dialog takes them. The editor shows its native dialog
## and the answer goes back to that page with `post_message` as
## `{"dialogResult":{"id","value"}}`. The chat dock and every editor screen
## that hosts a page answer the same way.

const FbCompat := preload("editor_compat.gd")


## Shows the dialog `dialog` asks for and answers `webview` when it closes.
static func show(webview: Control, dialog: Dictionary) -> void:
	var id: Variant = _json_id(dialog.get("id"))
	var kind := _text(dialog.get("kind"))
	var options: Dictionary = dialog.get("options") if dialog.get("options") is Dictionary else {}
	var multiple: bool = options.get("multiple") == true
	var mode := DisplayServer.FILE_DIALOG_MODE_OPEN_FILE
	if kind == "save":
		mode = DisplayServer.FILE_DIALOG_MODE_SAVE_FILE
	elif options.get("directory") == true:
		mode = DisplayServer.FILE_DIALOG_MODE_OPEN_DIR
	elif multiple:
		mode = DisplayServer.FILE_DIALOG_MODE_OPEN_FILES

	# plugin-dialog's defaultPath is a folder or a file: a folder that exists
	# opens there; anything else names the file, in its parent folder. The
	# export's save dialog passes a bare "My game.zip".
	var default_path := _text(options.get("defaultPath"))
	var directory := default_path
	var filename := ""
	if default_path != "" and not DirAccess.dir_exists_absolute(default_path):
		directory = default_path.get_base_dir()
		filename = default_path.get_file()

	var filters := PackedStringArray()
	var option_filters: Variant = options.get("filters")
	if option_filters is Array:
		for filter: Variant in option_filters:
			if not (filter is Dictionary):
				continue
			var patterns := PackedStringArray()
			var extensions: Variant = (filter as Dictionary).get("extensions")
			if extensions is Array:
				for extension: Variant in extensions:
					patterns.append("*." + str(extension))
			if not patterns.is_empty():
				filters.append("%s;%s" % [",".join(patterns), _text((filter as Dictionary).get("name"))])

	if not DisplayServer.has_feature(FbCompat.FEATURE_NATIVE_DIALOG_FILE):
		print("flockbay_editor: this editor has no native file dialog; answering null")
		answer(webview, id, null)
		return
	var error := DisplayServer.file_dialog_show(_text(options.get("title")), directory, filename, false, mode, filters, _on_closed.bind(webview, id, multiple))
	if error != OK:
		print("flockbay_editor: the file dialog did not open (%s); answering null" % error_string(error))
		answer(webview, id, null)


static func _on_closed(status: bool, selected: PackedStringArray, _filter_index: int, webview: Control, id: Variant, multiple: bool) -> void:
	var value: Variant = null
	if status and not selected.is_empty():
		if multiple:
			value = Array(selected)
		else:
			value = selected[0]
	answer(webview, id, value)


## The page's answer: the path, the paths, or null when the dialog was cancelled.
static func answer(webview: Control, id: Variant, value: Variant) -> void:
	if is_instance_valid(webview):
		webview.call(&"post_message", JSON.stringify({"dialogResult": {"id": id, "value": value}}))


## JSON numbers arrive as floats; an id goes back as the integer it was.
static func _json_id(value: Variant) -> Variant:
	if value is float:
		var number: float = value
		if number == floorf(number):
			return int(number)
	return value


static func _text(value: Variant) -> String:
	return value if value is String else ""
