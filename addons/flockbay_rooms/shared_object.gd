## "This object is networked": add this node as a child of a thing
## that already exists in the scene on every machine — a door, a crate, a
## platform — and its state travels with the session.
##
## It attaches one MultiplayerSynchronizer to its parent with
## `replication_interval` set explicitly (never Godot's per-frame default) and
## authority left with the host, who simulates the world. It is a mark on one
## object, applied by hand or by Director in ordinary Godot — there is no
## global switch that syncs everything, because that would be a lie.
##
## Outside a session the synchronizer has nothing to talk to and the object
## behaves exactly as in solo Play.
class_name FlockbaySharedObject
extends Node

## Seconds between synchronizer sends. Same cadence note as
## FlockbaySharedPlayers: 20 Hz planned, per-frame ruled out.
@export var replication_interval: float = 0.05

## Property paths on the parent that make this object "shared". Where it is,
## by default; extend in the inspector for the state that matters to the game.
@export var synced_properties: PackedStringArray = [":position", ":rotation"]


func _ready() -> void:
	var target := get_parent()
	if target == null:
		push_warning("FlockbaySharedObject has no parent to share.")
		return
	var synchronizer := MultiplayerSynchronizer.new()
	synchronizer.name = "FlockbaySharedSync"
	# This mark sits under the object it shares, and the synchronizer sits
	# under the mark — so the object itself is two levels up.
	synchronizer.root_path = NodePath("../..")
	synchronizer.replication_interval = replication_interval
	synchronizer.delta_interval = replication_interval
	var config := SceneReplicationConfig.new()
	for property in synced_properties:
		var path := NodePath(property)
		config.add_property(path)
		config.property_set_spawn(path, false)
		config.property_set_replication_mode(path, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
	synchronizer.replication_config = config
	add_child(synchronizer)
