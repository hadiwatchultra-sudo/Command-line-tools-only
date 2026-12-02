@tool
extends RefCounted
## The editor's own copy of the project settings, kept to what project.godot
## says.
##
## The editor reads project.godot once, as its process starts, and every save
## of project settings writes the whole file from that copy: the save Godot
## makes as its window opens, and any later one. The app, an agent's own tools
## and the developer all write the file while the editor runs (a world tool
## mounts the capability host there, Play mounts its autoloads, a setting is
## changed), so a save from a copy that never saw such a write takes it back
## out of the file.
##
## So whatever changes in the file is copied into the editor's copy, as it
## happens. A setting the file now names, or names with another value, is set.
## One the file named and no longer does goes back to Godot's default, or away
## when Godot has none for it. Only what changed in the file is touched, so a
## setting changed in the editor and not saved yet stays as the editor has it.
## Nothing is saved here: the copy changes and the file does not, and a setting
## put into the copy starts nothing (an autoload named this way is not loaded).
##
## Godot reloads the file itself when its window is focused again, which the
## host plugin answers for the creator. That reload waits for the focus, and is
## skipped when the file's modified time, counted in whole seconds, is not
## later than the editor's last save. This does not wait for the focus and does
## not go by the time.
##
## What it cannot reach: a write that lands after the editor has read the file
## and before this plugin is up, when the editor saves in between. The app
## holds its own writes until the plugin has said hello for that reason.
##
## Classes and behaviour are Godot 4.7.2's.

const PATH := "res://project.godot"
## How often the file is read. Read, not asked for its modified time: the time
## is in whole seconds, so a second write inside the same second does not move
## it, and the file is a few kilobytes.
const LOOK_EVERY_MSEC := 250
## The line the file opens with in its global section: the format's version,
## which Godot's own reader takes as the format and not as a setting.
const FORMAT_KEY := "config_version"

## The file as it was last read.
var _text := ""
## Every setting the file named when it was last read, as text.
var _named := {}
var _next_look_msec := 0


## Call every frame: reads the file four times a second.
func poll() -> void:
	var now := Time.get_ticks_msec()
	if now < _next_look_msec:
		return
	follow()


## Reads the file now and copies what changed in it into the editor's copy.
## Answers how many settings it changed there. A file that cannot be read or
## parsed at this moment (it is being replaced) changes nothing and is read
## again at the next look.
func follow() -> int:
	_next_look_msec = Time.get_ticks_msec() + LOOK_EVERY_MSEC
	var file := FileAccess.open(PATH, FileAccess.READ)
	if file == null:
		return 0
	var text := file.get_as_text()
	file.close()
	if text.is_empty() or text == _text:
		return 0
	var config := ConfigFile.new()
	if config.parse(text) != OK:
		return 0
	_text = text
	var named := {}
	var changed := 0
	for section in config.get_sections():
		var in_file_order := PackedStringArray()
		for key in config.get_section_keys(section):
			if section == "" and key == FORMAT_KEY:
				continue
			var name: String = key if section == "" else section + "/" + key
			var value: Variant = config.get_value(section, key)
			var as_text := var_to_str(value)
			named[name] = as_text
			in_file_order.append(name)
			if _named.has(name) and _named[name] == as_text:
				continue
			if not ProjectSettings.has_setting(name) or var_to_str(ProjectSettings.get_setting(name)) != as_text:
				ProjectSettings.set_setting(name, value)
				changed += 1
		_keep_file_order(in_file_order)
	for name: String in _named:
		if named.has(name) or not ProjectSettings.has_setting(name):
			continue
		var default: Variant = ProjectSettings.property_get_revert(name)
		if var_to_str(ProjectSettings.get_setting(name)) != var_to_str(default):
			ProjectSettings.set_setting(name, default)
			changed += 1
	_named = named
	return changed


## Whether the editor's copy holds a change the file does not have and a save
## would write: a setting the file names that the editor holds with another
## value or no longer holds, or one the file does not name that is away from
## Godot's default. Reloading the file would drop such a change. Asked of the
## file as it was last read; call `follow` first for the file as it is now.
func editor_copy_is_ahead() -> bool:
	for name: String in _named:
		if not ProjectSettings.has_setting(name) or var_to_str(ProjectSettings.get_setting(name)) != _named[name]:
			return true
	for property: Dictionary in ProjectSettings.get_property_list():
		var name := str(property.get("name", ""))
		# A save writes only the settings the Project Settings dialog shows.
		if _named.has(name) or not (int(property.get("usage", 0)) & PROPERTY_USAGE_EDITOR):
			continue
		if not ProjectSettings.has_setting(name):
			continue
		if var_to_str(ProjectSettings.get_setting(name)) != var_to_str(ProjectSettings.property_get_revert(name)):
			return true
	return false


## The settings of one section that Godot has no default for (autoloads, a
## game's own keys) keep the file's order among themselves, as they would after
## the editor read the file afresh. It is the order a save writes them in and
## the order autoloads start in. Settings Godot registers keep the place Godot
## gave them, which is how it tells its own settings from a project's.
static func _keep_file_order(names: PackedStringArray) -> void:
	var own := PackedStringArray()
	var places: Array[int] = []
	var in_order := true
	for name in names:
		if not ProjectSettings.has_setting(name) or ProjectSettings.property_get_revert(name) != null:
			continue
		var place := ProjectSettings.get_order(name)
		if not places.is_empty() and place < places[-1]:
			in_order = false
		own.append(name)
		places.append(place)
	if in_order:
		return
	places.sort()
	for index in own.size():
		ProjectSettings.set_order(own[index], places[index])
