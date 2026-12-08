
extends Node

const PORT := 7000
const DISCOVERY_PORT := 7001

var peer := ENetMultiplayerPeer.new()
var udp := PacketPeerUDP.new()

var announce_timer := 0.0
var room_name := ""
var discovered_rooms := {}
var discovery_started := false


func host_game():
	var error = peer.create_server(PORT, 2)
	if error != OK:
		print("HOST ERROR: ", error)
		return

	multiplayer.multiplayer_peer = peer
	print("HOST STARTED!")


func join_game(ip: String):
	var error = peer.create_client(ip, PORT)
	if error != OK:
		print("JOIN ERROR: ", error)
		return

	multiplayer.multiplayer_peer = peer
	print("CONNECTING TO HOST: ", ip)


func create_room(name: String):
	room_name = name

	if not udp.is_bound():
		var error = udp.bind(DISCOVERY_PORT)
		if error != OK:
			print("DISCOVERY ERROR: ", error)
			room_name = ""
			return

	udp.set_broadcast_enabled(true)
	print("ROOM CREATED: ", room_name)


func start_discovery():
	if not udp.is_bound():
		var error = udp.bind(DISCOVERY_PORT)
		if error != OK:
			print("DISCOVERY ERROR: ", error)
			return

	udp.set_broadcast_enabled(true)
	discovery_started = true
	print("SEARCHING FOR ROOMS...")


func _process(delta):
	while udp.get_available_packet_count() > 0:
		var packet = udp.get_packet()
		var received_message = packet.get_string_from_utf8()
		var sender_ip = udp.get_packet_ip()

		var parts = received_message.split("|")

		if parts.size() == 2:
			discovered_rooms[sender_ip] = {
				"name": parts[0],
				"port": int(parts[1])
			}

	if room_name == "":
		return

	announce_timer += delta

	if announce_timer >= 1.0:
		announce_timer = 0.0

		var announcement = room_name + "|" + str(PORT)
		udp.set_dest_address("255.255.255.255", DISCOVERY_PORT)
		udp.put_packet(announcement.to_utf8_buffer())
