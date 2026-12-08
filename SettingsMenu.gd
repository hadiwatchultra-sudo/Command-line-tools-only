
extends VBoxContainer
var previous_menu = "MainMenu"

const SAVE_PATH = "user://settings.cfg"

func _ready() -> void:
	var config = ConfigFile.new()
	var err = config.load(SAVE_PATH)

	var game_volume = 100.0
	var menu_volume = 100.0
	var saved_graphics = 1

	if err == OK:
		game_volume = config.get_value("Settings", "GameVolume", config.get_value("Settings", "Volume", 100.0))
		menu_volume = config.get_value("Settings", "MenuMusicVolume", 100.0)
		saved_graphics = config.get_value("Settings", "Graphics", 1)

	$VolumeSlider.value = game_volume
	$MenuMusicSlider.value = menu_volume

	$GraphicsOption.clear()
	$GraphicsOption.add_item("Low")
	$GraphicsOption.add_item("Medium")
	$GraphicsOption.add_item("High")

	_setup_graphics_popup()

	$GraphicsOption.select(saved_graphics)

	_apply_game_volume(game_volume)
	_apply_menu_volume(menu_volume)
	_apply_graphics(saved_graphics)


func _setup_graphics_popup() -> void:
	var popup = $GraphicsOption.get_popup()

	popup.add_theme_color_override("font_color", Color.WHITE)
	popup.add_theme_color_override("font_hover_color", Color.WHITE)

	popup.set_item_icon(0, _make_color_icon(Color.RED))
	popup.set_item_icon(1, _make_color_icon(Color.YELLOW))
	popup.set_item_icon(2, _make_color_icon(Color.GREEN))


func _make_color_icon(color: Color) -> ImageTexture:
	var image = Image.create(16, 16, false, Image.FORMAT_RGBA8)
	image.fill(color)

	var texture = ImageTexture.create_from_image(image)
	return texture


func _apply_game_volume(value: float) -> void:
	var engine_bus = AudioServer.get_bus_index("Engine")
	var environment_bus = AudioServer.get_bus_index("Environment")

	if engine_bus >= 0:
		AudioServer.set_bus_volume_linear(engine_bus, value / 100.0)

	if environment_bus >= 0:
		AudioServer.set_bus_volume_linear(environment_bus, value / 100.0)


func _apply_menu_volume(value: float) -> void:
	var music_bus = AudioServer.get_bus_index("Music")

	if music_bus >= 0:
		AudioServer.set_bus_volume_linear(music_bus, value / 100.0)


func _save_settings() -> void:
	var config = ConfigFile.new()

	config.set_value("Settings", "GameVolume", $VolumeSlider.value)
	config.set_value("Settings", "MenuMusicVolume", $MenuMusicSlider.value)
	config.set_value("Settings", "Graphics", $GraphicsOption.selected)

	config.save(SAVE_PATH)


func _on_volume_slider_value_changed(value: float) -> void:
	_apply_game_volume(value)
	_save_settings()


func _on_menu_music_slider_value_changed(value: float) -> void:
	_apply_menu_volume(value)
	_save_settings()


func _on_graphics_option_item_selected(index: int) -> void:
	_apply_graphics(index)
	_save_settings()


func _apply_graphics(index: int) -> void:
	match index:
		0:
			get_viewport().scaling_3d_scale = 0.5
		1:
			get_viewport().scaling_3d_scale = 0.75
		2:
			get_viewport().scaling_3d_scale = 1.0


func _on_back_button_pressed() -> void:
	var previous = get_tree().get_meta("previous_menu", "MainMenu")

	if previous == "PauseMenu":
		get_tree().change_scene_to_file("res://main.tscn")
	else:
		get_tree().change_scene_to_file("res://MainMenu.tscn")
