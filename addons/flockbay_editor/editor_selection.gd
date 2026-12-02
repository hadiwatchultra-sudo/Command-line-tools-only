@tool
extends Node
## What the developer has selected in the editor, for the chat: the lines
## picked in the Script editor while it is on screen, else the node picked in
## the Scene dock (not the scene's root, which is selected whenever a scene
## opens). Said as `changed` whenever it changes, and null when nothing is.
## The chat shows it as a chip the next message carries.

signal changed(selection: Variant)

## The most of a script selection the chat carries, in characters.
const SCRIPT_TEXT_MOST := 4000
## How often the Script editor's selection is read: it has no signal of its
## own for a selection that moves.
const READ_EVERY := 0.4

var _last := "null"
var _wait := 0.0


func _ready() -> void:
	EditorInterface.get_selection().selection_changed.connect(read)


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = READ_EVERY
	read()


## Reads the selection and says it when it changed.
func read() -> void:
	var now: Variant = current()
	var key := JSON.stringify(now)
	if key == _last:
		return
	_last = key
	changed.emit(now)


## The selection as the chat reads it, or null.
static func current() -> Variant:
	var lines: Variant = _script_selection()
	if lines != null:
		return lines
	return _node_selection()


static func _script_selection() -> Variant:
	var editor := EditorInterface.get_script_editor()
	if editor == null or not editor.is_visible_in_tree():
		return null
	var open := editor.get_current_editor()
	if open == null:
		return null
	var code := open.get_base_editor() as CodeEdit
	if code == null or not code.has_selection():
		return null
	var text := code.get_selected_text()
	if text.strip_edges() == "":
		return null
	if text.length() > SCRIPT_TEXT_MOST:
		text = text.substr(0, SCRIPT_TEXT_MOST)
	var script := editor.get_current_script()
	return {
		"kind": "script",
		"path": script.resource_path if script != null else "",
		"from": code.get_selection_from_line() + 1,
		"to": code.get_selection_to_line() + 1,
		"text": text,
	}


static func _node_selection() -> Variant:
	var nodes := EditorInterface.get_selection().get_selected_nodes()
	var root := EditorInterface.get_edited_scene_root()
	if nodes.is_empty() or root == null:
		return null
	var node: Node = nodes[0]
	if node == root or not root.is_ancestor_of(node):
		return null
	return {
		"kind": "node",
		"name": String(node.name),
		"type": node.get_class(),
		"path": String(root.get_path_to(node)),
		"scene": root.scene_file_path,
		"count": nodes.size(),
	}
