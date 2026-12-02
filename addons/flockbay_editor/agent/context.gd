@tool
extends RefCounted
## What the editor hands the chat about itself when the developer asks for it:
## `editor.context.errors`, the Debugger's current errors and warnings.
##
## Read only. Nothing here changes the project, the Debugger or the screen,
## and nothing is read until the app asks.
##
## The Debugger keeps a game's errors in its Errors tab, a two-column Tree in
## each session's ScriptEditorDebugger, and clears it as a run attaches
## (`ScriptEditorDebugger::start`, script_editor_debugger.cpp). Nothing in the
## scripting API reads that list, so it is read off the Tree as
## `_msg_error` writes it: a row per error under a hidden root, marked with
## the `_is_error` or `_is_warning` meta, the time in column 0, the title in
## column 1 (the function, then Godot's message), and `[file, line]` as its
## column 0 metadata when Godot knows a project file for it. Its children are
## the C++ condition, the source and the stack frames, each with the same
## metadata where Godot has one. Every ScriptEditorDebugger in the editor has
## one such Tree: it is the only two-column Tree in one.

const FbAgent := preload("agent.gd")

const TOPIC := "context"
## The most errors one answer carries unless `most` asks for fewer.
const ERRORS_MOST := 20
## The longest message one error carries, in characters.
const MESSAGE_MOST := 2000

var _host: EditorPlugin


func _init(host: EditorPlugin) -> void:
	_host = host


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"errors":
			return errors(params)
	return FbAgent.failure("unknown_method", "The editor has no context request called %s." % verb)


## `{errors: [{message, file, line, severity, time}], count, error_count,
## warning_count}`: the latest `most` (up to 20) rows of every Debugger
## session's Errors tab, oldest first, and how many rows there are in all.
## `file` is a `res://` path or Godot's own source file, empty when Godot named
## none; `line` is 0 then.
func errors(params: Dictionary) -> Variant:
	var most := clampi(int(params.get("most", ERRORS_MOST)), 1, ERRORS_MOST)
	var trees := _error_trees()
	if trees.is_empty():
		return FbAgent.failure("no_debugger", "The editor has no Debugger to read.")
	var rows: Array[Dictionary] = []
	var error_count := 0
	var warning_count := 0
	for tree: Tree in trees:
		var root := tree.get_root()
		if root == null:
			continue
		for item: TreeItem in root.get_children():
			var warning := item.has_meta("_is_warning")
			if not warning and not item.has_meta("_is_error"):
				continue
			if warning:
				warning_count += 1
			else:
				error_count += 1
			rows.append(_row(item, warning))
	var latest := rows.slice(maxi(0, rows.size() - most))
	return {
		"errors": latest,
		"count": rows.size(),
		"error_count": error_count,
		"warning_count": warning_count,
	}


## One row of the Errors tab as the app reads it.
static func _row(item: TreeItem, warning: bool) -> Dictionary:
	var place := _place(item)
	return {
		"message": item.get_text(1).strip_edges().left(MESSAGE_MOST),
		"file": place[0],
		"line": place[1],
		"severity": "warning" if warning else "error",
		"time": item.get_text(0).strip_edges(),
	}


## `[file, line]`: the row's own metadata, which Godot sets to the project
## file it names or else the top stack frame; failing that, the first child
## that has one; `["", 0]` when none does.
static func _place(item: TreeItem) -> Array:
	var own: Variant = _meta_place(item)
	if own != null:
		return own
	for child: TreeItem in item.get_children():
		var found: Variant = _meta_place(child)
		if found != null:
			return found
	return ["", 0]


static func _meta_place(item: TreeItem) -> Variant:
	var meta: Variant = item.get_metadata(0)
	if meta is Array and (meta as Array).size() >= 2 and str(meta[0]) != "":
		return [str(meta[0]), maxi(0, int(meta[1]))]
	return null


## The Errors tab's Tree in every Debugger session, in the order the Debugger
## shows its sessions.
func _error_trees() -> Array[Tree]:
	var found: Array[Tree] = []
	var base := EditorInterface.get_base_control()
	if base == null:
		return found
	for debugger: Node in base.find_children("*", "ScriptEditorDebugger", true, false):
		for tree: Node in debugger.find_children("*", "Tree", true, false):
			if tree is Tree and (tree as Tree).columns == 2:
				found.append(tree as Tree)
				break
	return found
