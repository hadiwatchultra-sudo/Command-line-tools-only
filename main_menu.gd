
extends Control

var selected_car := "Peugeot405"
var menu_music: AudioStreamPlayer

func _ready() -> void:
	selected_car = Global.selected_car
	$GarageMenu.visible = false

	# بارگذاری تنظیمات ذخیره‌شده
	var config = ConfigFile.new()
	if config.load("user://settings.cfg") == OK:
		var volume = config.get_value("Settings", "Volume", 100.0)
		AudioServer.set_bus_volume_linear(0, volume / 100.0)

		var graphics = config.get_value("Settings", "Graphics", 1)
		match graphics:
			0:
				get_viewport().scaling_3d_scale = 0.5
			1:
				get_viewport().scaling_3d_scale = 0.75
			2:
				get_viewport().scaling_3d_scale = 1.0

	# موسیقی منو
	menu_music = AudioStreamPlayer.new()
	menu_music.name = "MenuMusic"
	menu_music.volume_db = 0
	menu_music.bus = "Music"
	add_child(menu_music)

	var music = load("res://addons/flockbay_rooms/godotsteam/MENU.mp3") as AudioStreamMP3

	if music != null:
		music.loop = true
		menu_music.stream = music
		menu_music.play()
	else:
		print("Music not found!")


func _on_start_button_pressed() -> void:
	Global.selected_car = selected_car
	get_tree().remove_meta("previous_menu")
	get_tree().change_scene_to_file("res://GameModeMenu.tscn")


func _on_garage_button_pressed() -> void:
	$GarageMenu.visible = true


func _on_peugeot_405_button_pressed() -> void:
	selected_car = "Peugeot405"
	$GarageMenu/CarPreview.texture = load("res://addons/flockbay_rooms/Screenshot (317).png")


func _on_peugeot_206_button_pressed() -> void:
	selected_car = "Peugeot206"
	$GarageMenu/CarPreview.texture = load("res://addons/flockbay_rooms/Screenshot (316).png")


func _on_pride_button_pressed() -> void:
	selected_car = "Pride"
	$GarageMenu/CarPreview.texture = load("res://addons/flockbay_rooms/Screenshot (315).png")


func _on_settings_button_pressed() -> void:
	get_tree().set_meta("previous_menu", "MainMenu")
	get_tree().change_scene_to_file("res://SettingsMenu.tscn")


func _on_exit_button_pressed() -> void:
	Global.selected_car = selected_car
	get_tree().change_scene_to_file("res://CustomizationMenu.tscn")
