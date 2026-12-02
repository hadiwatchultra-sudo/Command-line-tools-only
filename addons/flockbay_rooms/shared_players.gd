## The shared starting player: one node that makes "everyone in the
## session has a player" true without any game writing spawner code.
##
## Add it anywhere in the main scene and point `player_scene` at the player.
## While a Flockbay rooms session runs, the host (Godot peer 1) spawns one
## instance per member under this node through a MultiplayerSpawner; every
## instance is named by its peer id, has its multiplayer authority set with
## `set_multiplayer_authority(name.to_int())`, and carries a
## MultiplayerSynchronizer whose `replication_interval` is set explicitly —
## never Godot's per-frame default, which runs roughly three times the planned
## bandwidth (close-out).
##
## Outside a session this node does nothing: no spawn, no sync, solo Play
## unchanged. Whether the player's own controller script honours authority
## (`is_multiplayer_authority()`) stays ordinary game code — Director's
## instructions carry that rule.
class_name FlockbaySharedPlayers
extends Node

## The player scene one of which each member gets. Required; without it this
## node reports plainly and spawns nobody.
@export var player_scene: PackedScene

## Seconds between synchronizer sends. 0.05 (20 Hz) is the planned cadence the
## bandwidth note derives — the engine's per-frame default (~60 Hz)
## is what it rules out.
@export var replication_interval: float = 0.05

## What "shared" means for a player: where it is. Property paths on the player
## scene root; both Node2D and Node3D spell these the same way. Extend in the
## inspector when the game shares more.
@export var synced_properties: PackedStringArray = [":position", ":rotation"]

var _spawner: MultiplayerSpawner = null


func _ready() -> void:
	_spawner = MultiplayerSpawner.new()
	_spawner.name = "Spawner"
	_spawner.spawn_path = NodePath("..")
	_spawner.spawn_function = _spawn_player
	add_child(_spawner)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	var rooms := get_node_or_null("/root/FlockbayRooms")
	if rooms != null:
		rooms.session_started.connect(_on_session_started)
		rooms.session_ended.connect(_on_session_ended)


func _in_session() -> bool:
	var rooms := get_node_or_null("/root/FlockbayRooms")
	return rooms != null and rooms.is_session_active()


func _on_session_started(_code: String) -> void:
	if not multiplayer.is_server():
		return
	if player_scene == null:
		push_warning("FlockbaySharedPlayers has no player_scene set, so nobody gets a player.")
		return
	_spawn_for(1)


func _on_peer_connected(id: int) -> void:
	if not _in_session() or not multiplayer.is_server():
		return
	if player_scene == null:
		push_warning("FlockbaySharedPlayers has no player_scene set, so nobody gets a player.")
		return
	_spawn_for(id)


func _on_peer_disconnected(id: int) -> void:
	if not multiplayer.is_server():
		return
	var node := get_node_or_null(NodePath(str(id)))
	if node != null:
		node.queue_free()


func _on_session_ended(_sentence: String) -> void:
	for child in get_children():
		if child != _spawner:
			child.queue_free()


func _spawn_for(id: int) -> void:
	if get_node_or_null(NodePath(str(id))) != null:
		return
	_spawner.spawn(id)


## Runs identically on every peer (MultiplayerSpawner replays it for late
## joiners), so the tree and the authority come out the same everywhere.
func _spawn_player(data: Variant) -> Node:
	var id := int(data)
	var player := player_scene.instantiate()
	player.name = str(id)
	player.set_multiplayer_authority(id)
	var synchronizer := MultiplayerSynchronizer.new()
	synchronizer.name = "FlockbaySharedSync"
	synchronizer.root_path = NodePath("..")
	synchronizer.replication_interval = replication_interval
	synchronizer.delta_interval = replication_interval
	var config := SceneReplicationConfig.new()
	for property in synced_properties:
		var path := NodePath(property)
		config.add_property(path)
		config.property_set_spawn(path, true)
		config.property_set_replication_mode(path, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	synchronizer.replication_config = config
	player.add_child(synchronizer)
	return player
