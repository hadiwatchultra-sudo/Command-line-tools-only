
extends Node3D
const MobileControlsScript = preload("res://scripts/mobile_controls.gd")

func _ready() -> void:
	print("PREVIOUS MENU: ", get_tree().get_meta("previous_menu", "NONE"))
	print("MAIN SCRIPT LOADED")
	var mobile_layer = CanvasLayer.new()
	mobile_layer.name = "MobileControlsLayer"
	add_child(mobile_layer)

	var mobile_controls = MobileControlsScript.new()
	mobile_layer.add_child(mobile_controls)
	mobile_controls.set_gameplay_active(false)
	await get_tree().create_timer(3.0).timeout

	# Engine Sound
	var engine = get_tree().root.find_child("EngineSound", true, false)

	if engine:
		engine.play()
		print("ENGINE SOUND PLAYING")
	else:
		print("ENGINE SOUND NOT FOUND")

	# Find car
	var car: Node = null

	for i in range(120):
		car = get_tree().root.find_child("Peugeot405", true, false)
		if car != null:
			break
		await get_tree().create_timer(0.5).timeout

	if car == null:
		print("Car not found!")
		return

	# Chase camera
	var chase_pivot = get_node_or_null("MovementLab/ArcadeCar/ChasePivot")

	if chase_pivot:
		chase_pivot.position.x = -0.5

	# Select car model
	var model_name = ""

	match Global.selected_car:
		"Peugeot405":
			model_name = "Groupe_2(Ghoori3d.ir)"
		"Peugeot206":
			model_name = "206(Ghoori3d.ir)"
		"Pride":
			model_name = "Pride"

	if model_name == "":
		print("Unknown car: ", Global.selected_car)
		return

	var car_path = "res://addons/flockbay_rooms/" + model_name + ".glb"
	var packed_scene = load(car_path) as PackedScene

	if packed_scene == null:
		print("Model not found: ", car_path)
		return

	# Replace car model
	var new_car = packed_scene.instantiate()
	var parent = car.get_parent()
	var index = car.get_index()

	new_car.name = Global.selected_car
	new_car.transform = car.transform

	if Global.selected_car == "Pride":
		new_car.rotate_y(deg_to_rad(270))
		new_car.scale *= 0.3

	parent.add_child(new_car)
	parent.move_child(new_car, index)

	# Cockpit camera
	var camera = get_node_or_null("MovementLab/ArcadeCar/CockpitCamera")

	if camera:
		match Global.selected_car:
			"Peugeot206":
				camera.position = Vector3(-0.3, 1.1, 0)
			"Pride":
				camera.position = Vector3(-1, 0.98, 0.9)
			"Peugeot405":
				camera.position = Vector3(-1.7, 1.4, 2.5)

	car.queue_free()

	print("NEW CAR: ", Global.selected_car)
	if get_tree().get_meta("previous_menu", "") == "PauseMenu":
		get_tree().remove_meta("previous_menu")

	await get_tree().process_frame




func _on_texture_button_pressed() -> void:
	pass # Replace with function body.


func _on_main_menu_button_pressed() -> void:
	pass # Replace with function body.
