@tool
extends EditorContextMenuPlugin
## "Ask Flockbay" in the Scene dock's and the Script editor's right-click
## menus: what is selected goes to the chat as its chip, and the chat takes
## the keyboard.

signal asked

const FB_TEXT := preload("text.gd")


func _popup_menu(_paths: PackedStringArray) -> void:
	add_context_menu_item(FB_TEXT.ASK_FLOCKBAY_MENU, _ask)


## The Scene dock hands the selected nodes and the Script editor its code
## editor; neither is needed, the selection is read fresh.
func _ask(_target: Variant = null) -> void:
	asked.emit()
