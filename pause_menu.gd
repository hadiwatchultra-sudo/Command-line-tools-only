
extends CanvasLayer

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process_input(false)
	set_process_unhandled_input(true)
	print("PAUSE MENU DISABLED")


func _unhandled_input(event: InputEvent) -> void:


	if event.is_action_pressed("ui_cancel"):
		print("PAUSE OPENED BY: ", event)
		print("ESC PRESSED - PAUSE TOGGLE")
		visible = not visible
		get_tree().paused = visible

		if visible:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

		get_viewport().set_input_as_handled()


func _on_texture_button_pressed() -> void:
	get_tree().paused = false
	hide()
	print("GAME RESUMED")


func _on_restart_button_pressed() -> void:
	print("RESTART CLICKED!")
	print("RESTART BUTTON PRESSED")
	get_tree().paused = false
	get_tree().reload_current_scene()


func _on_settings_button_pressed() -> void:
	get_tree().paused = false
	get_tree().set_meta("previous_menu", "PauseMenu")
	get_tree().change_scene_to_file("res://SettingsMenu.tscn")


func _on_main_menu_button_pressed() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file("res://MainMenu.tscn")
	print("MAIN MENU BUTTON WORKED")
