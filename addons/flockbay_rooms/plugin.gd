## Editor half of the rooms addon: registers the FlockbayRooms autoload and
## the project settings the addon still owns. Hosted rooms were cancelled
##; `flockbay/rooms/endpoint` is not registered — a default here
## would write the cancelled service's address into every project that
## enables the plugin. Projects the app prebuilds carry the remaining
## entries in project.godot already; enabling the plugin in a stock Godot
## editor produces the same wiring.
@tool
extends EditorPlugin

const AUTOLOAD_NAME := "FlockbayRooms"
const AUTOLOAD_PATH := "res://addons/flockbay_rooms/flockbay_rooms.gd"


func _enter_tree() -> void:
	if not ProjectSettings.has_setting("autoload/%s" % AUTOLOAD_NAME):
		add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)
	_ensure_setting("flockbay/rooms/friends_can_join", false)
	_ensure_setting("flockbay/rooms/game_id", "")
	# Empty until a published Steam app writes a real App ID.
	# Never default 480 — that id is the engineering check only.
	_ensure_setting("flockbay/steam/app_id", 0)



func _exit_tree() -> void:
	if ProjectSettings.has_setting("autoload/%s" % AUTOLOAD_NAME):
		remove_autoload_singleton(AUTOLOAD_NAME)


func _ensure_setting(name: String, default_value: Variant) -> void:
	if not ProjectSettings.has_setting(name):
		ProjectSettings.set_setting(name, default_value)
	ProjectSettings.set_initial_value(name, default_value)
