extends Control

func _on_single_player_button_pressed():
	get_tree().change_scene_to_file("res://World.tscn")


func _on_multiplayer_button_pressed():
	get_tree().change_scene_to_file("res://MultiplayerMenu.tscn")
