extends Control

func _on_host_button_pressed():
	MultiplayerManager.host_game()

func _on_join_button_pressed():
	get_tree().change_scene_to_file("res://JoinRoomMenu.tscn")

func _on_create_room_button_pressed():
	get_tree().change_scene_to_file("res://createroommenu.tscn")
