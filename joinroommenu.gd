extends Control

var last_rooms := []

func _ready():
	MultiplayerManager.start_discovery()
	refresh_rooms()

func _process(_delta):
	var current_rooms = MultiplayerManager.discovered_rooms.keys()

	if current_rooms != last_rooms:
		refresh_rooms()

func refresh_rooms():
	$RoomList.clear()
	last_rooms = MultiplayerManager.discovered_rooms.keys()

	for ip in last_rooms:
		var room = MultiplayerManager.discovered_rooms[ip]
		$RoomList.add_item(room["name"])

func _on_room_list_item_activated(index):
	if index < last_rooms.size():
		var ip = last_rooms[index]
		MultiplayerManager.join_game(ip)
