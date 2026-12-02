@tool
extends RefCounted
## A change to a scene worked on from its saved file (`scene_edit.gd`,
## `changes_for`), made at once: the same calls a command makes on the
## editor's undo history, with the do steps run in order at `commit_action`
## and the undo steps dropped. Such a scene is not open in the editor, so it
## has no history; its file is what changes, and the editor stays on the
## scene the creator has open.

## An argument not given. Godot before 4.5 has no variadic functions, so the
## methods that take the editor's own arguments take nine, each defaulting to
## this, and pass on the ones given.
const UNSET := &"_flockbay_argument_not_given"

var _steps: Array[Callable] = []
## What an undo would have put back: a node a step took out of the scene,
## freed once the change is made, since nothing will put it back.
var _kept_for_undo: Array[Object] = []


func create_action(_name: String, _merge_mode: int = 0, _context: Object = null, _backward_undo_ops: bool = false, _mark_unsaved: bool = true) -> void:
	_steps.clear()
	_kept_for_undo.clear()


func add_do_method(object: Object, method: StringName, a0: Variant = UNSET, a1: Variant = UNSET, a2: Variant = UNSET, a3: Variant = UNSET, a4: Variant = UNSET, a5: Variant = UNSET, a6: Variant = UNSET, a7: Variant = UNSET, a8: Variant = UNSET) -> void:
	var args := _given([a0, a1, a2, a3, a4, a5, a6, a7, a8])
	_steps.append(func() -> void: object.callv(method, args))


func add_do_property(object: Object, property: StringName, value: Variant) -> void:
	_steps.append(func() -> void: object.set(property, value))


func add_do_reference(_object: Object) -> void:
	pass


func add_undo_method(_object: Object, _method: StringName, _a0: Variant = UNSET, _a1: Variant = UNSET, _a2: Variant = UNSET, _a3: Variant = UNSET, _a4: Variant = UNSET, _a5: Variant = UNSET, _a6: Variant = UNSET, _a7: Variant = UNSET, _a8: Variant = UNSET) -> void:
	pass


func add_undo_property(_object: Object, _property: StringName, _value: Variant) -> void:
	pass


func add_undo_reference(object: Object) -> void:
	_kept_for_undo.append(object)


func commit_action(execute: bool = true) -> void:
	if execute:
		for step in _steps:
			step.call()
	for kept in _kept_for_undo:
		var node := kept as Node
		if node != null and is_instance_valid(node) and node.get_parent() == null:
			node.queue_free()
	_steps.clear()
	_kept_for_undo.clear()


static func _given(arguments: Array) -> Array:
	return arguments.filter(func(argument: Variant) -> bool: return not (argument is StringName and argument == UNSET))
