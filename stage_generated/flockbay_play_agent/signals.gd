extends RefCounted

## Signals watched for one call: every emission of each, with the moment of
## the game it came at (the time handler's stamp) and its arguments, encoded
## as flockbay_game_get encodes a value (a node by its path). A signal that
## fires for a single frame, such as body_entered or a game's own caught, is
## heard however briefly the state it marks lasts.
##
## Each watch is a connection of this object's own, made as the call begins
## and taken off as it ends: nothing stays connected to the game. One that
## names a node or signal that is not there is said beside the others and
## costs them nothing.

const Codec := preload("codec.gd")
const MOST_WATCHES := 16
const MOST_EMISSIONS := 200

var _agent: Node
var _reader: Object
## Each watch: {node, path, signal, callable}.
var _watches := []
var _emissions := []
var _dropped := 0
var _problems := []


func _init(agent: Node, tree_reader: Object) -> void:
	_agent = agent
	_reader = tree_reader


## Connects each of `asked`, [{node, signal}]. Empty when the list could be
## read, else the words for what is wrong with it.
func begin(asked: Variant) -> String:
	var example := "[{\"node\": \"Goal\", \"signal\": \"body_entered\"}]"
	if not (asked is Array) or (asked as Array).is_empty():
		return "signals is a list of {node, signal}, such as %s." % example
	if (asked as Array).size() > MOST_WATCHES:
		return "signals takes at most %d watches, not %d." % [MOST_WATCHES, (asked as Array).size()]
	for entry in asked:
		if not (entry is Dictionary) or str(entry.get("node", "")).strip_edges().is_empty() or str(entry.get("signal", "")).strip_edges().is_empty():
			return "Each entry of signals is {node, signal}, such as %s." % example
		var node_asked := str(entry["node"]).strip_edges()
		var signal_name := str(entry["signal"]).strip_edges()
		var found: Variant = _reader.resolve_node(node_asked)
		if Codec.is_error(found):
			_problems.append({"node": node_asked, "signal": signal_name, "error": Codec.error_body(found)})
			continue
		var node: Node = found
		if not node.has_signal(signal_name):
			var names := PackedStringArray()
			for described in node.get_signal_list():
				names.append(str(described["name"]))
			_problems.append({"node": node_asked, "signal": signal_name, "error": {
				"code": "unknown_signal",
				"message": "%s has no signal '%s'.%s" % [node.get_path(), signal_name, Codec.suggest(signal_name, names)],
			}})
			continue
		var callable := _heard.bind(_watches.size())
		node.connect(signal_name, callable)
		_watches.append({"node": node, "path": str(node.get_path()), "signal": signal_name, "callable": callable})
	return ""


## Whether any watch heard an emission.
func heard_any() -> bool:
	return not _emissions.is_empty()


## The emissions heard so far, the first first.
func emissions() -> Array:
	return _emissions


## Takes every connection off, and answers {emissions, dropped?, problems?}.
func end() -> Dictionary:
	for watch in _watches:
		var node: Variant = watch["node"]
		if is_instance_valid(node) and (node as Node).is_connected(watch["signal"], watch["callable"]):
			(node as Node).disconnect(watch["signal"], watch["callable"])
	_watches.clear()
	var out := {"emissions": _emissions}
	if _dropped > 0:
		out["dropped"] = _dropped
	if not _problems.is_empty():
		out["problems"] = _problems
	return out


## One emission: the signal's own arguments, then the watch's index bound
## after them.
func _heard(a0: Variant = Codec.UNSET, a1: Variant = Codec.UNSET, a2: Variant = Codec.UNSET, a3: Variant = Codec.UNSET, a4: Variant = Codec.UNSET, a5: Variant = Codec.UNSET, a6: Variant = Codec.UNSET, a7: Variant = Codec.UNSET, a8: Variant = Codec.UNSET, a9: Variant = Codec.UNSET) -> void:
	var args := Codec.given([a0, a1, a2, a3, a4, a5, a6, a7, a8, a9])
	var index: int = args.pop_back()
	if _emissions.size() >= MOST_EMISSIONS:
		_dropped += 1
		return
	var watch: Dictionary = _watches[index]
	var scene := _agent.get_tree().current_scene
	var encoded := []
	for argument in args:
		encoded.append(Codec.to_json(argument, scene))
	var heard := {"node": watch["path"], "signal": watch["signal"], "args": encoded}
	var time: Object = _agent.handler("time")
	if time != null:
		heard["at"] = time.stamp()
	_emissions.append(heard)
