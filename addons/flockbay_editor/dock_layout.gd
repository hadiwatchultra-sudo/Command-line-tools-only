@tool
extends RefCounted
## Godot's own docks, put back beside the chat after a view that closes them.
##
## They come back as Godot lays them out: its Default layout (Editor > Editor
## Layout > Default, or the developer's own when they saved one over it),
## asked of that menu the way a press asks it. It opens every dock the feature
## profile in hand allows, each in its own slot and order with the first in
## front, and leaves a dock that shows only while its subject is selected
## (TileMap, Polygon) to the editor (editor_node.cpp:6657-6696,
## editor_dock_manager.cpp:525-618). The chat's dock is not in that layout
## and stays where it is. Opening the docks one by one would not do: closing
## them one by one left each remembering the place it had once those before
## it were gone, so they come back in another order.
##
## Godot's arrangement is a column of docks on each side of the view, and the
## chat is a column more, its own, the window's full height: no other dock is
## kept in it in Beginner and Simple. In Full the chat is a dock like any
## (hosted_view.gd `chat_docks_like_any`) and its column is not kept; the fit
## below still runs while the chat is alone in the leftmost column. Where the
## window is too narrow for all of them (the
## editor then runs off the window's right edge and cuts the Inspector):
##
## 1. the docks fold into one column right of the view: what Godot keeps left
##    of the view above, what it keeps right of it below;
## 2. the chat gives up the width still missing, down to CHAT_LEAST_WIDTH.
##
## The chat's width is where its column starts, not a fixed size: its dock's
## least width is the view's floor (hosted_view.gd `chat_least_width`), and
## the column is put at the width by the editor's own split, which the
## developer drags as any dock's edge. A width they drag to is theirs: the
## view keeps it (`chat_width_chosen`) and the column is put back at it.
##
## A dock that lands in the chat's column anyway (dragged there, or a layout
## saved with one there) is moved out of it: on the editor's open, Godot's
## docks are laid out again as above; later, that dock goes to the column
## beside the chat, as the developer grouped it.
##
## Whether they fit is measured, the docks' own least widths against the
## window, so it holds at any editor scale and with any dock a developer's
## own plugins add. Which docks move is read from the layout Godot just
## saved, by slot, so no dock is named here. A fold is a layout like any the
## developer saves: it is handed to Godot through its own saved layouts and
## taken out of them again, and after it the arrangement is the developer's
## to change, kept with the project as Godot keeps it, the chat's column
## excepted.
##
## Everything reached for is Godot 4.7.2's: the Editor Layout menu and its
## order, the `dock_N` keys of a saved layout, the main split's name.

const FbChatDock := preload("chat_dock.gd")
const FbCompat := preload("editor_compat.gd")

## The split that holds the dock columns and the view.
const MAIN_SPLIT := "DockHSplitMain"
## The section a project's saved layout keeps its docks in.
const SAVED_DOCKS := "docks"
## The name the folded layout goes under in Godot's saved layouts while it is
## handed over.
const HANDED_OVER := "Flockbay docks"
## Frames a new arrangement takes to be laid out before it is measured.
const SETTLE_FRAMES := 3

const LEFT_OF_THE_VIEW: Array[int] = [EditorDock.DOCK_SLOT_LEFT_UR, EditorDock.DOCK_SLOT_LEFT_BR]
const RIGHT_OF_THE_VIEW: Array[int] = [EditorDock.DOCK_SLOT_RIGHT_UL, EditorDock.DOCK_SLOT_RIGHT_BL, EditorDock.DOCK_SLOT_RIGHT_UR, EditorDock.DOCK_SLOT_RIGHT_BR]
## The chat's column: its slot, and the slot under it, which stays empty.
const CHAT_SLOT := EditorDock.DOCK_SLOT_LEFT_UL
const UNDER_THE_CHAT := EditorDock.DOCK_SLOT_LEFT_BL
## The narrowest the chat gets to make room for Godot's docks, in pixels at
## 100 %: the composer and a reply still read at this width.
const CHAT_LEAST_WIDTH := 360.0
## How long after a dock moves the column waits to read the project's saved
## layout: Godot writes it a moment after the change, not with it.
const LAYOUT_SAVED_AFTER_SEC := 1.0
## Moves tried for one dock in the chat's column before it is left there and
## said: a dock Godot will not move must not reload the layout without end.
const MOVE_ATTEMPTS := 2


## The chat, and the width its view gives it (hosted_view.gd `chat_width`),
## in pixels at 100 %, which it narrows from only to fit the docks.
var _chat: FbChatDock = null
var _chat_width := 0.0
## The least the developer can drag the chat to, in pixels at 100 %.
var _chat_least := 0.0
## The editor split whose drags are read for the developer's own width, and
## the chat's column in it.
var _watched_split: SplitContainer = null
var _watched_column: Control = null
## Counts the column's placements, so a newer one stops an older one.
var _placing := 0
## The width the chat was last given, so a change is said once.
var _chat_width_given := 0.0
## A move out of the chat's column is waiting for Godot's saved layout.
var _moving := false
var _move_attempts := 0


## The chat, which every fit counts.
func setup(chat: FbChatDock) -> void:
	_chat = chat


## The developer dragged the chat's column to `width` (pixels at 100 %), and
## it is the width the chat is put back at from now on.
signal chat_width_chosen(width: float)


## The width the view gives the chat, and the least it can be dragged to; the
## chat takes the width, less what the docks still need (`fit_chat`), once
## the editor has laid the change out.
func set_chat_width(width: float, least: float) -> void:
	_chat_width = width
	_chat_least = least
	refit_chat()


## `fit_chat` a few frames from now, when the containers have re-sorted after
## a change of window size, view or layout.
func refit_chat() -> void:
	await _settle()
	fit_chat()


## Puts the docks back and fits them beside the chat: as the developer last
## had them when `own` holds their saved docks (plugin.gd `DOCKS_OWN_FILE`),
## else as Godot lays them out. Takes a few frames; a caller need not wait for
## it.
func bring_back(own: ConfigFile = null) -> void:
	var layouts := _find_layouts_menu()
	if layouts == null:
		print("flockbay_editor: no Editor Layout menu in this editor; open the docks from Editor > Editor Docks")
		return
	if own != null and own.has_section(SAVED_DOCKS):
		var chat_key := _chat_key()
		_hand_over(layouts, func(by_slot: Dictionary) -> void: _with_the_chat(by_slot, chat_key), own)
		print("flockbay_editor: the docks are back as the developer had them")
	elif not _press_default(layouts):
		print("flockbay_editor: no Default in this editor's Editor Layout menu")
		return
	else:
		print("flockbay_editor: the docks are back as Godot lays them out")
	await _fit(layouts)


## Folds the docks into one column if they do not fit beside the chat at the
## width its view gives it, then fits the chat to what is left.
func _fit(layouts: PopupMenu) -> void:
	await _settle()
	if _chat_width > 0.0 and _width_needed_with_chat(_chat_width) > _window_width() and is_instance_valid(layouts):
		print("flockbay_editor: the docks need %d of a window %d wide; folding them into one column" % [
			_width_needed_with_chat(_chat_width), _window_width()])
		_hand_over(layouts, _into_one_column)
		await _settle()
	fit_chat()


## Gives the chat the width its view asks for, less the width the docks and
## the view still miss in this window, and never less than CHAT_LEAST_WIDTH.
## Measured again whenever the window changes size, so a wider window gives
## the chat its width back.
func fit_chat() -> void:
	# Measured only once the column is the chat's alone: a dock under it
	# widens the column past the chat.
	if not is_instance_valid(_chat) or _chat_width <= 0.0 or chat_column_shared():
		return
	var scale := EditorInterface.get_editor_scale()
	var missing := float(_width_needed_with_chat(_chat_width) - _window_width())
	var least := minf(CHAT_LEAST_WIDTH, _chat_width)
	var width := clampf(_chat_width - maxf(0.0, missing) / scale, least, _chat_width)
	if not is_equal_approx(width, _chat_width_given):
		if width < _chat_width:
			print("flockbay_editor: the chat is %d wide (of %d) so Godot's docks fit beside it" % [roundi(width), roundi(_chat_width)])
		if missing - (_chat_width - width) * scale > 0.0:
			print("flockbay_editor: the docks need %d of a window %d wide with the chat at its least width" % [
				_width_needed_with_chat(width), _window_width()])
	_give_chat(width)


func _give_chat(width: float) -> void:
	_chat_width_given = width
	# Held at the width at once; the floor drops to the view's least once the
	# split beside the column holds it there instead.
	_chat.set_least_width(width)
	_place_column(width)


## Puts the editor's split beside the chat's column where the column is
## `width` (pixels at 100 %), then lowers the dock's least width to the
## view's floor, so the developer can drag the column narrower or wider. The
## split's offset is first made to say where the column already is, then
## moved by what is still missing, measured again once.
func _place_column(width: float) -> void:
	_placing += 1
	var placing := _placing
	var found := _column_split()
	if found.is_empty() or _chat_least <= 0.0 or _chat_least >= width:
		return
	var split: SplitContainer = found["split"]
	var column: Control = found["column"]
	_watch_drags(split, column)
	await _settle()
	if placing != _placing or not is_instance_valid(split) or not is_instance_valid(column):
		return
	split.clamp_split_offset()
	_chat.set_least_width(_chat_least)
	var wanted := roundi(width * EditorInterface.get_editor_scale())
	for attempt in 2:
		await _settle()
		if placing != _placing or not is_instance_valid(split) or not is_instance_valid(column):
			return
		var missing := wanted - roundi(column.size.x)
		if absi(missing) <= 1:
			return
		var offsets := split.split_offsets
		if offsets.is_empty():
			return
		offsets[0] += missing
		split.split_offsets = offsets


## The editor's horizontal split the chat's column is the first of, and that
## column: its first separator is the column's free edge. Empty when the chat
## sits anywhere else.
func _column_split() -> Dictionary:
	if not is_instance_valid(_chat):
		return {}
	var branch: Node = _chat
	while branch.get_parent() != null:
		var parent := branch.get_parent()
		if parent is SplitContainer and not (parent as SplitContainer).vertical:
			for child in parent.get_children():
				if child is Control and (child as Control).visible:
					return {"split": parent, "column": branch} if child == branch else {}
			return {}
		branch = parent
	return {}


func _watch_drags(split: SplitContainer, column: Control) -> void:
	_watched_column = column
	if _watched_split == split:
		return
	if is_instance_valid(_watched_split) and _watched_split.drag_ended.is_connected(_on_split_dragged):
		_watched_split.drag_ended.disconnect(_on_split_dragged)
	_watched_split = split
	split.drag_ended.connect(_on_split_dragged)


## A split's edge was let go: when it moved the chat's edge, that width is the
## developer's, in this editor and the next.
func _on_split_dragged() -> void:
	if not is_instance_valid(_watched_column) or chat_column_shared():
		return
	var width := _watched_column.size.x / EditorInterface.get_editor_scale()
	if absf(width - _chat_width_given) <= 1.0:
		return
	_chat_width = width
	_chat_width_given = width
	chat_width_chosen.emit(width)


## Whether the chat is docked in the editor's leftmost column, as Beginner and
## Simple keep it: not floating, closed, or in another column, where Full lets
## the developer put it.
func chat_in_its_column() -> bool:
	return not _column_split().is_empty()


## Whether another dock shares the chat's column: a tab beside the chat in its
## slot, or a dock showing in the slot under it.
func chat_column_shared() -> bool:
	if not is_instance_valid(_chat):
		return false
	var slot := _chat.get_parent() as TabContainer
	if slot == null:
		return false
	if slot.get_tab_count() > 1:
		return true
	var column := slot.get_parent()
	if column == null:
		return false
	for sibling in column.get_children():
		if sibling != slot and sibling is TabContainer:
			var under := sibling as TabContainer
			if under.visible and under.get_tab_count() > 0:
				return true
	return false


## Moves any dock out of the chat's column. `opening` says the editor has just
## restored the project's layout: a dock there was put there by a layout saved
## with one in it, and Godot's docks are laid out again (`bring_back`). Later,
## a dock there was dragged there: it goes to the column beside the chat, with
## the docks it was grouped with. A caller asks every so often; this does
## nothing while the column is the chat's alone or a move is under way.
func keep_chat_column(opening: bool) -> void:
	if _moving:
		return
	if not chat_column_shared():
		_move_attempts = 0
		return
	if _move_attempts >= MOVE_ATTEMPTS:
		if _move_attempts == MOVE_ATTEMPTS:
			_move_attempts += 1
			print("flockbay_editor: a dock is still in the chat's column after %d moves; it is left there" % MOVE_ATTEMPTS)
		return
	_moving = true
	_move_attempts += 1
	await EditorInterface.get_base_control().get_tree().create_timer(LAYOUT_SAVED_AFTER_SEC).timeout
	if chat_column_shared():
		if opening:
			print("flockbay_editor: the saved layout had a dock in the chat's column; Godot's docks are laid out again beside the chat")
			await bring_back()
		else:
			var layouts := _find_layouts_menu()
			if layouts != null:
				print("flockbay_editor: a dock was moved into the chat's column; it goes to the column beside the chat")
				_hand_over(layouts, _out_of_the_chat_column.bind(_chat_key()))
				await _fit(layouts)
	_moving = false


## The chat's name in a saved layout: its layout key, else its title.
func _chat_key() -> String:
	return _chat.layout_key if _chat.layout_key != "" else _chat.title


func _settle() -> void:
	var tree := EditorInterface.get_base_control().get_tree()
	for frame in SETTLE_FRAMES:
		await tree.process_frame


func _window_width() -> int:
	return EditorInterface.get_base_control().get_window().size.x


## The width `_width_needed` would be with the chat at `chat_width` (in
## pixels at 100 %), in the window's pixels.
func _width_needed_with_chat(chat_width: float) -> int:
	var needed := _width_needed()
	if _chat == null:
		return needed
	return ceili(needed - _chat.get_combined_minimum_size().x + chat_width * EditorInterface.get_editor_scale())


## The least width the dock columns and the view take, with the margin the
## editor keeps on each side of them; 0 when this editor has no such split.
##
## The view's column is only as wide as the screen showing needs, and the
## screens differ: the 3D screen's toolbar needs about 700 at 100 %, a screen
## with nothing in it needs none. So the column is counted at its widest
## screen, which is what it takes once the developer goes there.
func _width_needed() -> int:
	var base := EditorInterface.get_base_control()
	var split := base.find_child(MAIN_SPLIT, true, false) as Control
	if split == null:
		return 0
	var needed := split.get_combined_minimum_size().x
	var screens := FbCompat.editor_screens()
	var widest_screen := 0.0
	for screen in screens.get_children():
		if screen is Control:
			widest_screen = maxf(widest_screen, (screen as Control).get_combined_minimum_size().x)
	for column in split.get_children():
		if column is Control and column.is_ancestor_of(screens):
			needed += maxf(0.0, widest_screen - (column as Control).get_combined_minimum_size().x)
	return ceili(needed + 2.0 * split.global_position.x)


## Save Layout and Delete Layout, a separator, then Default.
static func _press_default(layouts: PopupMenu) -> bool:
	for index in layouts.item_count - 1:
		if layouts.is_item_separator(index):
			layouts.id_pressed.emit(layouts.get_item_id(index + 1))
			return true
	return false


## Found by what it is wired to, not by its words, which are translated: the
## editor's own node answers it. A menu wired to anything else is passed over
## without asking for a method name, which a C# delegate does not have.
static func _find_layouts_menu() -> PopupMenu:
	var editor := EditorInterface.get_base_control().get_tree().root.get_child(0)
	for node in EditorInterface.get_base_control().find_children("*", "PopupMenu", true, false):
		for connection: Dictionary in node.get_signal_connection_list("id_pressed"):
			var callable: Callable = connection["callable"]
			if callable.get_object() != editor:
				continue
			if String(callable.get_method()).ends_with("_layout_menu_option"):
				return node as PopupMenu
	return null


## The docks of every slot right and left of the view, in one column right of
## it: the left ones above, the right ones below.
static func _into_one_column(by_slot: Dictionary) -> void:
	var above := PackedStringArray()
	var below := PackedStringArray()
	for slot in LEFT_OF_THE_VIEW:
		above.append_array(by_slot[slot])
		by_slot[slot] = PackedStringArray()
	for slot in RIGHT_OF_THE_VIEW:
		below.append_array(by_slot[slot])
		by_slot[slot] = PackedStringArray()
	by_slot[EditorDock.DOCK_SLOT_RIGHT_UL] = above
	by_slot[EditorDock.DOCK_SLOT_RIGHT_BL] = below


## The chat alone in its slot, the slot under it empty: a dock beside the chat
## goes to the top of the column beside it, the docks under the chat to its
## bottom, each ahead of what was there, in the order and grouping they had.
## A chat found in another slot comes back to its own.
static func _out_of_the_chat_column(by_slot: Dictionary, chat_key: String) -> void:
	var beside := PackedStringArray()
	for slot: int in by_slot:
		if slot == CHAT_SLOT:
			continue
		var names: PackedStringArray = by_slot[slot]
		var at := names.find(chat_key)
		if at >= 0:
			names.remove_at(at)
			by_slot[slot] = names
	for name in by_slot[CHAT_SLOT]:
		if name != chat_key:
			beside.append(name)
	var below: PackedStringArray = by_slot[UNDER_THE_CHAT]
	by_slot[CHAT_SLOT] = PackedStringArray([chat_key])
	by_slot[UNDER_THE_CHAT] = PackedStringArray()
	by_slot[EditorDock.DOCK_SLOT_LEFT_UR] = beside + (by_slot[EditorDock.DOCK_SLOT_LEFT_UR] as PackedStringArray)
	by_slot[EditorDock.DOCK_SLOT_LEFT_BR] = below + (by_slot[EditorDock.DOCK_SLOT_LEFT_BR] as PackedStringArray)


## The chat in its own slot when the layout has it nowhere: a layout from the
## developer's own Godot names no chat.
static func _with_the_chat(by_slot: Dictionary, chat_key: String) -> void:
	for slot: int in by_slot:
		if chat_key in (by_slot[slot] as PackedStringArray):
			return
	var names: PackedStringArray = by_slot.get(CHAT_SLOT, PackedStringArray())
	names.insert(0, chat_key)
	by_slot[CHAT_SLOT] = names


## A saved layout names a slot's docks under `dock_<slot + 1>`.
static func _key(slot: int) -> String:
	return "dock_%d" % (slot + 1)


## Reads the layout Godot saved for this project a moment ago, or `source`
## when given, moves the docks as `fold` says, and has Godot load the result
## through its saved layouts.
func _hand_over(layouts: PopupMenu, fold: Callable, source: ConfigFile = null) -> void:
	var paths := EditorInterface.get_editor_paths()
	var saved := source if source != null else ConfigFile.new()
	if (source == null and saved.load(paths.get_project_settings_dir().path_join("editor_layout.cfg")) != OK) or not saved.has_section(SAVED_DOCKS):
		print("flockbay_editor: this project has no saved dock layout to fold")
		return
	var by_slot := {}
	for slot in EditorDock.DOCK_SLOT_MAX:
		by_slot[slot] = str(saved.get_value(SAVED_DOCKS, _key(slot), "")).split(",", false)
	fold.call(by_slot)

	var store_path := paths.get_config_dir().path_join("editor_layouts.cfg")
	var store := ConfigFile.new()
	var had_a_store := FileAccess.file_exists(store_path)
	if had_a_store and store.load(store_path) != OK:
		print("flockbay_editor: Godot's saved layouts did not read; the docks are left as they are")
		return
	for key in saved.get_section_keys(SAVED_DOCKS):
		store.set_value(HANDED_OVER, key, saved.get_value(SAVED_DOCKS, key))
	for slot: int in by_slot:
		# The bottom panel is no part of a fold: its docks, and whether one of
		# them is open, stay as the saved layout has them.
		if slot == EditorDock.DOCK_SLOT_BOTTOM:
			continue
		var names: PackedStringArray = by_slot[slot]
		if names.is_empty():
			if store.has_section_key(HANDED_OVER, _key(slot)):
				store.erase_section_key(HANDED_OVER, _key(slot))
			continue
		store.set_value(HANDED_OVER, _key(slot), ",".join(names))
		store.set_value(HANDED_OVER, _key(slot) + "_selected_tab_idx", 0)
	# Each dock's own saved state sits in a section of its own under the layout's.
	for section in saved.get_sections():
		if section.begins_with(SAVED_DOCKS + "/"):
			for key in saved.get_section_keys(section):
				store.set_value(HANDED_OVER + section.trim_prefix(SAVED_DOCKS), key, saved.get_value(section, key))
	if store.save(store_path) != OK:
		print("flockbay_editor: Godot's saved layouts could not be written; the docks are left as they are")
		return

	# Godot loads the saved layout whose name is the text of the item pressed,
	# and reads that text at the index the item's id names. An item added with
	# no id of its own gets its index for one.
	layouts.add_item(HANDED_OVER)
	var index := layouts.item_count - 1
	layouts.id_pressed.emit(layouts.get_item_id(index))
	layouts.remove_item(index)

	for section in store.get_sections():
		if section == HANDED_OVER or section.begins_with(HANDED_OVER + "/"):
			store.erase_section(section)
	if had_a_store:
		store.save(store_path)
	else:
		DirAccess.remove_absolute(store_path)
