
extends Control

func _ready() -> void:
	var saved_color: Color = Global.car_colors.get(
		Global.selected_car,
		Color.WHITE
	)

	$CustomizationOptions/CarColorPicker.color = saved_color

	$CustomizationOptions/CarColorPicker.color_changed.connect(
		_on_car_color_changed
	)

	$Button.pressed.connect(_on_back_button_pressed)


func _on_car_color_changed(color: Color) -> void:
	Global.car_colors[Global.selected_car] = color
	print("SAVED CAR: ", Global.selected_car)
	print("SAVED COLOR: ", color)


func _on_back_button_pressed() -> void:
	get_tree().change_scene_to_file("res://MainMenu.tscn")
