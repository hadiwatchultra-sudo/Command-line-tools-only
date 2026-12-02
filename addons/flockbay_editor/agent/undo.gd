@tool
extends RefCounted
## `editor.undo.run {redo, agent}`: the editor's own Ctrl+Z (or Ctrl+Shift+Z),
## so the editor decides what to undo exactly as it does for the creator, and
## the answer names the action it was. It takes back only the asking agent's
## own change (`FbScene.action_prefix`): when the step it would take is
## anyone else's (another agent's, the creator's own), nothing
## is pressed, or what was pressed is put back, and the answer names that
## change. The creator's own Ctrl+Z is the editor's, and never comes here.
##
## The host hides the editor's menu bar, and a hidden menu bar answers none of
## its shortcuts, so the key is put to the bar's menus directly. That works
## the same whether the bar is showing or not. The class names reached for are Godot 4.7.2's.
##
## A scene whose history moved is saved after it, because Play runs the game
## from its files; one that is Flockbay's own is left unsaved and says so.

const TOPIC := "undo"

const FbUtil := preload("util.gd")
const FbCompat := preload("../editor_compat.gd")
const FbScene := preload("scene_edit.gd")
const FbPolicy := preload("policy.gd")

## What an agent may not change; the router hands every command set the one
## the app sent.
var policy: RefCounted = FbPolicy.new()


func _init(_host: EditorPlugin) -> void:
	pass


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"run":
			return run(params)
	return FbUtil.error("unknown_method", "The editor has no undo request called %s." % verb)


func run(params: Dictionary) -> Variant:
	var refused: Variant = policy.refuse_before_arrival()
	if refused != null:
		return refused
	var redo := bool(params.get("redo", false))
	var mine := FbScene.action_prefix(params)
	var manager := FbCompat.undo_redo()
	var histories: Array[UndoRedo] = [manager.get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY)]
	var root := EditorInterface.get_edited_scene_root()
	if root != null:
		histories.append(manager.get_history_undo_redo(manager.get_object_history_id(root)))
	var before: Array[int] = []
	var next: Array[String] = []
	for history in histories:
		before.append(history.get_current_action())
		var step := _next_step(history, redo)
		if step != "":
			next.append(step)
	if next.is_empty():
		return FbUtil.error("nothing_to_undo", "There was nothing to %s in the editor." % ("redo" if redo else "undo"))
	if not next.any(func(step: String) -> bool: return step.begins_with(mine)):
		return _not_yours(next[0], redo)

	var bar := _menu_bar()
	if bar == null:
		return FbUtil.error("editor_changed", "The editor's menus were not found, so nothing was %s. This Godot differs from the one the app ships: reopen the game." % ("redone" if redo else "undone"))
	_press(bar, redo)

	for i in histories.size():
		var history := histories[i]
		if history.get_current_action() == before[i]:
			continue
		var action := history.get_current_action_name() if redo else history.get_action_name(before[i])
		# The editor took another history's step: put it back as it was.
		if not action.begins_with(mine):
			_press(bar, not redo)
			return _not_yours(action, redo)
		var result := {"undone": not redo, "action": action}
		var current := EditorInterface.get_edited_scene_root()
		if i > 0 and current != null and current.scene_file_path != "":
			var owned: Variant = policy.refuse_scene(current)
			result["saved"] = FbScene.save(current) if owned == null else "Not saved: " + str(FbUtil.error_body(owned)["message"])
		return result
	return FbUtil.error("nothing_to_undo", "There was nothing to %s in the editor." % ("redo" if redo else "undo"))


## The step `history` would take next: the action an undo takes back, or the
## one a redo does again; "" for none.
static func _next_step(history: UndoRedo, redo: bool) -> String:
	if redo:
		return history.get_action_name(history.get_current_action() + 1) if history.has_redo() else ""
	return history.get_action_name(history.get_current_action()) if history.has_undo() else ""


## The editor's own Ctrl+Z, or Ctrl+Shift+Z, put to its menus.
static func _press(bar: MenuBar, redo: bool) -> void:
	var press := InputEventKey.new()
	press.keycode = KEY_Z
	press.command_or_control_autoremap = true
	press.shift_pressed = redo
	press.pressed = true
	for menu in bar.get_children():
		if menu is PopupMenu and (menu as PopupMenu).activate_item_by_event(press, false):
			break


static func _not_yours(step: String, redo: bool) -> Dictionary:
	return FbUtil.error("another_change_on_top", "The %s change in the editor is \"%s\", which is not yours, so nothing was %s. flockbay_undo takes back only your own last change while it is the last one there: leave it, or change your own work back with the node and script tools." % [
		"next" if redo else "last", step, "redone" if redo else "undone"])


## Looked up on every ask: the editor rebuilds its menus when its settings
## change.
func _menu_bar() -> MenuBar:
	var found := EditorInterface.get_base_control().find_children("*", "MenuBar", true, false)
	return found[0] as MenuBar if not found.is_empty() else null
