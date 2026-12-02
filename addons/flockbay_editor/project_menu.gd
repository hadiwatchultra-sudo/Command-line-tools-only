@tool
extends RefCounted
## "Export in Ship…" in Godot's own Project menu, right above Godot's
## Export…: a developer who reaches for Export there finds Ship's Export beside
## it, in Flockbay's window, with a tooltip that tells the two apart, and
## Godot's own items stay as they are.
##
## Export… is found by its shortcut (`editor/export`), the object Godot's
## menu and Editor Settings share, so the item is placed in any editor
## language. Godot clears the Project menu and fills it again when the main
## menu changes form (Editor Settings › Interface › Editor: Collapse Main Menu,
## Use Embedded Menu), keeping the same PopupMenu, so the item is put back
## above Export… each time the menu is about to open.

signal pressed

const FbCompat := preload("editor_compat.gd")
const EXPORT_SHORTCUT := "editor/export"
## The item's id in the Project menu. Godot's own ids there are its menu
## options, none of them negative, and the editor's handler does nothing with
## an id no option has, so this one is Flockbay's alone.
const ITEM_ID := -7461

var _menu: PopupMenu = null
var _label := ""
var _tooltip := ""


## Adds the item, with `tooltip` saying where it goes beside Godot's own
## Export…. False when the editor's menus hold no Export…, which says so in
## Output.
func attach(label: String, tooltip := "") -> bool:
	_label = label
	_tooltip = tooltip
	_menu = _project_menu()
	if _menu == null:
		print("flockbay_editor: Godot's Project menu has no Export… (%s); %s is not added" % [EXPORT_SHORTCUT, label])
		return false
	_menu.about_to_popup.connect(_place)
	_menu.id_pressed.connect(_on_id_pressed)
	_place()
	return true


func detach() -> void:
	if not is_instance_valid(_menu):
		_menu = null
		return
	if _menu.about_to_popup.is_connected(_place):
		_menu.about_to_popup.disconnect(_place)
	if _menu.id_pressed.is_connected(_on_id_pressed):
		_menu.id_pressed.disconnect(_on_id_pressed)
	var at := _menu.get_item_index(ITEM_ID)
	if at != -1:
		_menu.remove_item(at)
	_menu = null


## Puts the item directly above Export…, adding it when the menu was filled
## again without it.
func _place() -> void:
	if not is_instance_valid(_menu):
		return
	var export_at := _export_index(_menu)
	if export_at == -1:
		return
	var at := _menu.get_item_index(ITEM_ID)
	if at == -1:
		_menu.add_item(_label, ITEM_ID)
		at = _menu.item_count - 1
		if _tooltip != "":
			_menu.set_item_tooltip(at, _tooltip)
	if at > export_at:
		FbCompat.move_menu_item(_menu, at, export_at)
	elif at < export_at - 1:
		FbCompat.move_menu_item(_menu, at, export_at - 1)


func _on_id_pressed(id: int) -> void:
	if id == ITEM_ID:
		pressed.emit()


## Opens Godot's own Export dialog, as Project › Export… does: the menu's own
## handler runs with Export…'s id. False when the editor's menus hold no
## Export…, which says so in Output.
static func open_export_dialog() -> bool:
	var menu := _project_menu()
	if menu == null:
		print("flockbay_editor: Godot's Project menu has no Export… (%s); the Export dialog is not opened" % EXPORT_SHORTCUT)
		return false
	menu.id_pressed.emit(menu.get_item_id(_export_index(menu)))
	return true


## The PopupMenu holding Export…, from the editor's main menu as it is built
## now (a MenuBar, or the Main Menu button's submenus); null when none does.
static func _project_menu() -> PopupMenu:
	for node in EditorInterface.get_base_control().find_children("*", "PopupMenu", true, false):
		var popup := node as PopupMenu
		if _export_index(popup) != -1:
			return popup
	return null


## Where Export… is in `popup`, or -1. An editor older than 4.6 hands no script
## its shortcuts, so there Export… is found by its words, as an English editor
## shows them.
static func _export_index(popup: PopupMenu) -> int:
	var shortcut := FbCompat.shortcut(EXPORT_SHORTCUT)
	if shortcut == null and FbCompat.keeps_shortcuts():
		return -1
	for index in popup.item_count:
		if shortcut != null and popup.get_item_shortcut(index) == shortcut:
			return index
		if shortcut == null and popup.get_item_text(index).trim_suffix("…").trim_suffix("...") == "Export":
			return index
	return -1
