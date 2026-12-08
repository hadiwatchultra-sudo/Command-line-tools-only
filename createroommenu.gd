extends Control

var creating := false

func _on_create_button_pressed():
	if creating:
		return

	creating = true

	var room_name = $RoomNameInput.text.strip_edges()

	if room_name == "":
		print("اسم گروه رو وارد کن!")
		creating = false
		return

	MultiplayerManager.create_room(room_name)
	MultiplayerManager.host_game()
	get_tree().change_scene_to_file("res://World.tscn")
