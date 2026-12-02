extends RefCounted

## What the screen said before a press and what changed after it, for the
## input handler's verify option: a before-and-after record of each press, and
## flags drawn from it by fixed rules. Nothing here judges words: a flag is a
## fact about what changed, and the AI reads the copy itself.
##
## The screen is read from the scene tree, never guessed: every Control shown
## (visible in the tree; the app's own layers and the agent left out), the
## text it shows (the tree handler's ui_text), a toggle button's state and a
## Range's value, and every Window shown (a popup, a dialog) with its title and
## its own controls. The engine's tooltip (the PopupPanel the hover shows,
## theme type TooltipPanel, a game's custom tooltip inside it included) is no
## part of the screen: it comes and goes with the hover and answers no press. A
## panel is a Window, or a Control whose theme gives it a "panel" stylebox
## that is not empty (a Panel, a PanelContainer, a PopupPanel, a
## TabContainer), that holds text. Panels are listed outermost first, one
## inside another folded into it.
##
## Before a press: the control the press goes to (for a mouse press, the one
## the engine routes a press at the cursor to, through the tree handler's
## press_target; the focused one for a key or an action) and its text, or
## `no_control` saying why no Control takes a mouse press there; the panels
## shown and their text, the hovered and the focused control, the panel the
## press comes from (the nearest panel above the pressed control that holds
## more text than its own, else the nearest node that does), and the
## selection. The selection is what the press is about, read as a path sets
## out: the panel the cursor's last hover opened (the outermost Control or
## Window that became visible after that hover began, and holds text) when the
## path's target is in it; else the panel that holds the target.
##
## At the press the selection is looked for where it was: itself while it
## shows, else the node at its path, else the outermost panel holding text
## that covers the middle of its rect (a panel the game freed and built again
## in the same place is found there). Nothing there is `selection_gone`, a
## fact on the record and not a flag: a hover-opened panel may close as the
## cursor leaves for a press that is about something else.
##
## After it, read on every frame or tick until the screen has changed and then
## stayed as it is for SETTLE_QUIET_MS, at most SETTLE_MOST_MS (one that never
## changes is read the whole time, as a dead click is judged): the controls
## whose text appeared, went or changed; the panels that opened or closed; the
## nodes the scene tree gained or lost, and a change of scene; each signal the
## pressed control emitted, with the connections the game made to it (one that
## only the engine or nobody is connected to is not a change); the focus; the
## lines the game logged and its errors, through a Logger added for the record
## alone; each exit the press made (exits.gd); and on request the frame before
## and after, side by side, as the picture handler takes them.
##
## The baseline: the screen is read as the cursor comes to rest before the
## press (the path's rest, or BASELINE_MS) and again at the press. A control
## whose text or showing changed in between (a clock, a counter, a blinking
## light) is live, and its changes after the press are listed apart, before
## and after, but are not the press's. A node whose children came or went in
## between is busy, and so is a log that printed: their churn after the press,
## and the nodes inside what came or went with it, are not the press's
## either. Every timeline that verifies a press adds what it saw on its own
## looks (the Tracker): a text or state that changed in place, and a parent
## whose children came or went, while no verified press was pending and the
## cursor had rested BASELINE_MS, is live or busy for the rest of the run, and
## so is a text or state whose digits alone changed while the cursor moved.
## So a clock that ticks every few seconds, or traffic a game spawns every
## twenty, is known before a later press however short its own timeline is.
## Other changes that follow the cursor (a hover that rewrites a label or
## rebuilds a panel) are not learnt this way. Errors always count.
##
## The flags:
## - `no_change`: nothing on screen (a text, a toggle or a value, a control or
##   panel shown or hidden, the picture when one was asked), in the scene tree,
##   the pressed control's connected signals, the focus or the log changed,
##   and no exit was made: a dead button, or a press that reached no Control.
## - `exit_only`: the press handed an address out of the game and nothing else
##   changed, so a player whose page did not open sees nothing happen.
## - `panel_switched`: positive evidence that what the path set out for is not
##   what was shown in its place at the press: that place leads with another
##   proper name than the selection did (its first name, the item it is
##   about; a name that only moved down, as a rival in a list does, is not
##   it), or, with names on neither side, another first text beyond its
##   digits while the selection's own first text is gone; or, when the
##   selection was the target's own panel, the press landed in another panel.
##   A panel freed and built again with the same content is not a switch, nor
##   is a card that gained or lost lines under the same name.
## - `names_differ`: a proper name in the dialog the press opened (the panels
##   that opened that hold a button the player can press: a question or a
##   choice; their buttons' text left out) is in neither the panel the press
##   came from nor the pressed control's text. A hint for the AI's own read of
##   the copy, never a verdict.
##
## Proper names: quoted spans, and runs of capitalised words (a cased letter
## first, in any script with letter case; `&` and `+` between two of them
## joins them into one name), leaving out a lone capitalised word that starts
## a text or a sentence (each control's text starts one), words in all
## capitals (headings, key caps, acronyms), numbers, and every address (a URL,
## an email, a path, a domain). A trailing possessive is dropped. A name is in
## a text when it is part of it, ignoring case, or, for a run of three words
## or more that started a sentence, when the run without its first word is
## ("Hover Lumen Textiles" is in a text that says "Lumen Textiles"). A script
## without letter case gives names only from quotes.

const Codec := preload("codec.gd")
const Path := preload("path.gd")
## The most an after window waits for the screen to change and settle.
const SETTLE_MOST_MS := 2500
## How long the screen stays as it is, once it changed, to count as settled.
const SETTLE_QUIET_MS := 300
## How long the screen is read before a press with no path rest to read it in.
const BASELINE_MS := 150
const TEXT_MOST := 240
const LIST_MOST := 12
const PANELS_MOST := 8
const NAME_WORDS_MOST := 6
## The longest side of each of the two frames a record shows.
const PICTURE_SIDE := 640
## A picture diff samples GRID x GRID cells; a cell changed when a channel
## moved more than CELL_TOLERANCE, and the pictures differ past CHANGED_SHARE.
const PICTURE_GRID := 48
const PICTURE_CELL_TOLERANCE := 0.08
const PICTURE_CHANGED_SHARE := 0.004
## How the agent marks an answer it could not give (flockbay_play_agent.gd).
const FAILURE_KEY := "__flockbay_agent_failure__"
const QUOTES := [["\"", "\""], ["“", "”"], ["«", "»"], ["„", "“"], ["「", "」"], ["『", "』"]]
## Characters that end a sentence, so the word after starts one.
const SENTENCE_ENDS := ".!?:;。！？"
## Signs that bind the capitalised words either side of them into one name.
const NAME_CONNECTORS := "&+"
## The theme type the engine's tooltip window carries.
const TOOLTIP_VARIATION := &"TooltipPanel"


## A step's `verify`, or the timeline's: `{pictures}` for a press to record,
## null for none, or the words for what is wrong with it.
static func options(value: Variant, named: String) -> Variant:
	var shape := "%s is true, or {\"pictures\": true} to see the frame before and after each press." % named
	if value == null or (value is bool and not value):
		return null
	if value is bool:
		return {"pictures": false}
	if not (value is Dictionary):
		return shape
	for key in value:
		if key != "pictures" or not (value[key] is bool):
			return shape
	return {"pictures": bool((value as Dictionary).get("pictures", false))}


## Reading the screen out of the scene tree, and the names in its text.
class Screen:
	## The screen now: `entries` {id: {node, path, text, kind, state?}}, each
	## shown Control with text or a state and each shown Window with a title,
	## in tree order (`kind` is text, button, state or title); `shown` {id:
	## node}, every shown Control and Window; `sig`, a number that changes
	## when any of them does, `live` ids' text left out.
	static func read(agent: Node, reader: Object, live: Dictionary = {}) -> Dictionary:
		var root := agent.get_tree().root
		var entries := {}
		var shown := {}
		var pending: Array = [root]
		while not pending.is_empty():
			var node: Node = pending.pop_back()
			if node == agent or reader.is_app_layer(node):
				continue
			if node is CanvasItem and not (node as CanvasItem).is_visible_in_tree():
				continue
			if node is Window and node != root and (not (node as Window).visible or is_tooltip(node)):
				continue
			if node != root and (node is Control or node is Window):
				shown[node.get_instance_id()] = node
				var entry := entry_of(node, reader)
				if not entry.is_empty():
					entries[node.get_instance_id()] = entry
			var children := node.get_children(node is Window)
			for index in range(children.size() - 1, -1, -1):
				pending.append(children[index])
		return {"entries": entries, "shown": shown, "sig": signature(entries, shown, live)}

	## A number that changes when a shown node, a text or a state does.
	static func signature(entries: Dictionary, shown: Dictionary, live: Dictionary) -> int:
		var sig := shown.size()
		for id in shown:
			if not live.has(id):
				sig = _mix(sig, id)
		for id in entries:
			if not live.has(id):
				var entry: Dictionary = entries[id]
				sig = _mix(sig, (str(entry["text"]) + "|" + str(entry.get("state", ""))).hash())
		return sig

	static func _mix(seed: int, value: int) -> int:
		return seed ^ (value + 0x9e3779b9 + (seed << 6) + (seed >> 2))

	## What a shown node says: a Control's text (`kind` button for a
	## BaseButton, with `state` on or off for a toggle), a Range's value
	## (`state`), a Window's title; empty when it says nothing.
	static func entry_of(node: Node, reader: Object) -> Dictionary:
		if node is Window:
			var title := (node as Window).title.strip_edges()
			return {"node": node, "path": str(node.get_path()), "text": title, "kind": "title"} if not title.is_empty() else {}
		var control := node as Control
		if control is BaseButton:
			var button := control as BaseButton
			var entry := {"node": node, "path": str(node.get_path()), "text": str(reader.ui_text(control)), "kind": "button"}
			if button.toggle_mode:
				entry["state"] = "on" if button.button_pressed else "off"
			return entry if not (str(entry["text"]).is_empty() and not entry.has("state")) else {}
		if control is Range and not (control is ScrollBar):
			return {"node": node, "path": str(node.get_path()), "text": "", "kind": "state", "state": str(snappedf((control as Range).value, 0.001))}
		var text := str(reader.ui_text(control))
		return {"node": node, "path": str(node.get_path()), "text": text, "kind": "text"} if not text.is_empty() else {}

	## Whether a node is a panel: a Window, or a Control that draws a panel.
	static func is_panel(node: Node) -> bool:
		if node is Window:
			return true
		if node is Control and (node as Control).has_theme_stylebox("panel"):
			return not ((node as Control).get_theme_stylebox("panel") is StyleBoxEmpty)
		return false

	## Whether a node is the engine's tooltip window.
	static func is_tooltip(node: Node) -> bool:
		return node is Window and (node as Window).theme_type_variation == TOOLTIP_VARIATION

	## Whether a live node is the tooltip or inside it.
	static func in_tooltip(node: Variant) -> bool:
		if not is_instance_valid(node) or not (node is Node):
			return false
		return is_tooltip(node) or is_tooltip((node as Node).get_viewport())

	## Whether a node holds, shown, a button the player can press.
	static func holds_button(node: Node) -> bool:
		var pending: Array = [node]
		while not pending.is_empty():
			var at: Node = pending.pop_back()
			if at is CanvasItem and not (at as CanvasItem).is_visible_in_tree():
				continue
			if at is Window and (not (at as Window).visible or is_tooltip(at)):
				continue
			if at is BaseButton and not (at as BaseButton).disabled:
				return true
			pending.append_array(at.get_children(at is Window))
		return false

	## Where a shown node is drawn in the game's view: a Control's rect, an
	## embedded Window's; null for one the view does not show.
	static func view_rect(node: Node, reader: Object) -> Variant:
		if node is Control:
			return reader.ui_view_rect(node)
		if node is Window and (node as Window).is_embedded():
			var window := node as Window
			var at: Variant = reader.to_view(window.get_embedder(), Vector2(window.position))
			return Rect2(at as Vector2, Vector2(window.size)) if at != null else null
		return null

	## The panel shown now over the middle of `rect`: the outermost panel that
	## holds text and covers that point, the last drawn when several do; null
	## when none does. `shown` is a read's shown nodes.
	static func panel_at(rect: Rect2, shown: Dictionary, reader: Object) -> Node:
		var point := rect.get_center()
		var covering := []
		for id in shown:
			var node: Node = shown[id]
			if not is_panel(node):
				continue
			var placed: Variant = view_rect(node, reader)
			if placed == null or not (placed as Rect2).has_point(point):
				continue
			if texts_under(node, reader, true).is_empty():
				continue
			covering.append(node)
		var outer := outermost(covering)
		return outer[outer.size() - 1] if not outer.is_empty() else null

	## The texts shown at and under `node`, in tree order, one per control
	## (a Window's title first); buttons' with `buttons`.
	static func texts_under(node: Node, reader: Object, buttons: bool) -> PackedStringArray:
		var out := PackedStringArray()
		var pending: Array = [node]
		while not pending.is_empty():
			var at: Node = pending.pop_back()
			if at is CanvasItem and not (at as CanvasItem).is_visible_in_tree():
				continue
			if at is Window and (not (at as Window).visible or is_tooltip(at)):
				continue
			if at is Control or at is Window:
				var entry := entry_of(at, reader)
				if not entry.is_empty() and entry["kind"] != "state" and not str(entry["text"]).is_empty() and (buttons or entry["kind"] != "button"):
					out.append(str(entry["text"]))
			var children := at.get_children(at is Window)
			for index in range(children.size() - 1, -1, -1):
				pending.append(children[index])
		return out

	## The panel a control is in, as a press on it comes from it: the nearest
	## panel above it that holds text besides its own, else the nearest node
	## above it that does. Null when none does below the current scene's root,
	## which holds the whole screen.
	static func panel_of(control: Node, reader: Object) -> Node:
		var root := control.get_tree().root
		var scene := control.get_tree().current_scene
		var own := texts_under(control, reader, true).size()
		var fallback: Node = null
		var node := control.get_parent()
		while node != null and node != root and node != scene:
			if node is CanvasItem or node is Window:
				if texts_under(node, reader, true).size() > own:
					if is_panel(node):
						return node
					if fallback == null:
						fallback = node
			node = node.get_parent()
		return fallback

	## Each panel shown, outermost first, one inside another folded into it:
	## {path, class, text}.
	static func panels(shown: Dictionary, reader: Object) -> Array:
		var out := []
		var listed := []
		for id in shown:
			if out.size() >= PANELS_MOST:
				break
			var node: Node = shown[id]
			if not is_panel(node):
				continue
			var inside := false
			for outer: Node in listed:
				if outer.is_ancestor_of(node):
					inside = true
					break
			if inside:
				continue
			var texts := texts_under(node, reader, true)
			if texts.is_empty():
				continue
			listed.append(node)
			out.append(brief(node, texts))
		return out

	## A node as a record names it: path, class, and the text it shows, cut.
	static func brief(node: Node, texts: PackedStringArray) -> Dictionary:
		var out := {"path": str(node.get_path()), "class": Codec.type_name(node)}
		var text := " / ".join(texts)
		if not text.is_empty():
			out["text"] = text.left(TEXT_MOST)
		return out

	## Whether a node is shown now.
	static func showing(node: Variant) -> bool:
		if not is_instance_valid(node):
			return false
		if node is CanvasItem:
			return (node as CanvasItem).is_visible_in_tree()
		if node is Window:
			return (node as Window).visible
		return true

	## The outermost of `nodes`: those with no ancestor among them.
	static func outermost(nodes: Array) -> Array:
		var out := []
		for node: Node in nodes:
			var inside := false
			for other: Node in nodes:
				if other != node and other.is_ancestor_of(node):
					inside = true
					break
			if not inside:
				out.append(node)
		return out

	## The proper names in `texts`, each as first written, in the order they
	## are read.
	static func names(texts: PackedStringArray) -> PackedStringArray:
		var out := PackedStringArray()
		for found in found_names(texts):
			out.append(found["name"])
		return out

	## The proper names in `texts`, each text read as its own run of
	## sentences, in reading order, each once: {name, loose}. `loose` is the
	## name without its first word when that word started a sentence, so it
	## may be a capital only for that ("Hover Lumen Textiles"), else "".
	static func found_names(texts: PackedStringArray) -> Array:
		var out := []
		var seen := {}
		for text in texts:
			var plain := without_addresses(text)
			var spans := _quoted(plain) + _capitalised(plain)
			spans.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
			for span: Array in spans:
				var key := str(span[1]).to_lower()
				if key.is_empty() or seen.has(key):
					continue
				seen[key] = true
				out.append({"name": span[1], "loose": span[2]})
		return out

	## `text` with every address in it (a URL, an email, a path, a domain)
	## taken out, so no word of one reads as a name.
	static func without_addresses(text: String) -> String:
		var out := ""
		var from := 0
		for token in _tokens.search_all(text):
			if not _is_address(token.get_string()):
				continue
			out += text.substr(from, token.get_start() - from) + " / "
			from = token.get_end()
		return out + text.substr(from)

	static var _tokens := RegEx.create_from_string("\\S+")

	static func _is_address(token: String) -> bool:
		var word := token
		while not word.is_empty() and not _word_char(word[word.length() - 1]) and word[word.length() - 1] != "/":
			word = word.left(word.length() - 1)
		if word.contains("://") or word.begins_with("www.") or word.contains("\\"):
			return true
		var at := word.find("@")
		if at > 0 and word.find(".", at) > at + 1:
			return true
		if word.count("/") >= 2 or (word.contains("/") and word.contains(".")):
			return true
		# A domain or a file name: a dot between two letters.
		for index in range(1, word.length() - 1):
			if word[index] == "." and _cased(word[index - 1]) and _cased(word[index + 1]):
				return true
		return false

	static func _quoted(text: String) -> Array:
		var out := []
		for pair in QUOTES:
			var from := 0
			while true:
				var open := text.find(pair[0], from)
				if open < 0:
					break
				var close := text.find(pair[1], open + 1)
				if close < 0:
					break
				var inner := text.substr(open + 1, close - open - 1).strip_edges()
				if not inner.is_empty() and inner.length() <= 40 and inner.split(" ", false).size() <= NAME_WORDS_MOST:
					out.append([open, inner, ""])
				from = close + 1
		return out

	## Runs of capitalised words, scanned word by word, each [where, name,
	## loose]: a word is letters, digits and the apostrophes and hyphens
	## inside them; a connector between two capitalised words joins them.
	static func _capitalised(text: String) -> Array:
		var out := []
		var run := PackedStringArray()
		var run_at := 0
		var run_starts_sentence := false
		var sentence_start := true
		# A connector met after the run's last word, waiting for the next.
		var joiner := ""
		var index := 0
		var size := text.length()
		while index < size:
			var ch := text[index]
			if not _word_char(ch):
				if ch == "\n" or SENTENCE_ENDS.contains(ch):
					_end_run(run, run_at, run_starts_sentence, out)
					run = PackedStringArray()
					joiner = ""
					sentence_start = true
				elif NAME_CONNECTORS.contains(ch) and not run.is_empty() and joiner.is_empty():
					joiner = ch
				elif not ch.strip_edges().is_empty():
					# Other punctuation between words ends a run.
					_end_run(run, run_at, run_starts_sentence, out)
					run = PackedStringArray()
					joiner = ""
				index += 1
				continue
			var end := index
			while end < size and (_word_char(text[end]) or ((text[end] == "'" or text[end] == "’" or text[end] == "-") and end + 1 < size and _word_char(text[end + 1]))):
				end += 1
			var word := text.substr(index, end - index)
			if _capital(word):
				if run.is_empty():
					run_starts_sentence = sentence_start
					run_at = index
				elif not joiner.is_empty():
					run.append(joiner)
				run.append(word)
			else:
				_end_run(run, run_at, run_starts_sentence, out)
				run = PackedStringArray()
			joiner = ""
			index = end
			sentence_start = false
		_end_run(run, run_at, run_starts_sentence, out)
		return out

	static func _end_run(run: PackedStringArray, at: int, starts_sentence: bool, out: Array) -> void:
		if run.is_empty():
			return
		if run.size() == 1 and starts_sentence:
			return
		var words := run.slice(0, NAME_WORDS_MOST)
		while NAME_CONNECTORS.contains(words[words.size() - 1]):
			words.remove_at(words.size() - 1)
		var last := words[words.size() - 1]
		for possessive in ["'s", "’s"]:
			if last.to_lower().ends_with(possessive):
				words[words.size() - 1] = last.left(last.length() - 2)
		var loose := ""
		# The first word may be capitalised only for starting the sentence;
		# a connector after it binds it into the name. One word left is too
		# common a match ("Electronics" of two companies), so the loose form
		# keeps two at least.
		if starts_sentence and words.size() >= 3 and not NAME_CONNECTORS.contains(words[1]):
			loose = " ".join(words.slice(1))
		out.append([at, " ".join(words), loose])

	static func _word_char(ch: String) -> bool:
		var code := ch.unicode_at(0)
		if ch.to_upper() != ch.to_lower():
			return true
		if ch >= "0" and ch <= "9":
			return true
		return TextServerManager.get_primary_interface().is_valid_letter(code)

	static func _cased(ch: String) -> bool:
		return ch.to_upper() != ch.to_lower()

	## A word that starts with a capital of a cased script and is not written
	## all in capitals: a number, a heading's word, a key cap or an acronym is
	## no name.
	static func _capital(word: String) -> bool:
		var first := word[0]
		if first.to_upper() == first.to_lower() or first != first.to_upper():
			return false
		return word != word.to_upper()

	## The names of `found` (found_names) that are not part of `text`,
	## ignoring case: neither the name nor its loose form is in it.
	static func missing_from(found: Array, text: String) -> PackedStringArray:
		var lower := text.to_lower()
		var out := PackedStringArray()
		for name: Dictionary in found:
			if lower.contains(str(name["name"]).to_lower()):
				continue
			if not str(name["loose"]).is_empty() and lower.contains(str(name["loose"]).to_lower()):
				continue
			out.append(name["name"])
		return out

	## Whether two found names name the same thing, ignoring case: one's name
	## or loose form is the other's.
	static func same_name(a: Dictionary, b: Dictionary) -> bool:
		var forms := [str(a["name"]).to_lower()]
		if not str(a["loose"]).is_empty():
			forms.append(str(a["loose"]).to_lower())
		if forms.has(str(b["name"]).to_lower()):
			return true
		return not str(b["loose"]).is_empty() and forms.has(str(b["loose"]).to_lower())

	## Whether a scene event (`scene_event`) is churn of `busy`, the paths of
	## parents whose children came or went: its parent is one, or it lies
	## inside a node one of them holds, a subtree that came or went with it.
	## The root and the current scene count for their own children only,
	## since everything is inside them.
	static func churn(event: Dictionary, busy: Dictionary, agent: Node) -> bool:
		if busy.has(event["parent"]):
			return true
		var tree := agent.get_tree()
		var scene := str(tree.current_scene.get_path()) if tree.current_scene != null else ""
		var path := str(event["path"])
		for parent: String in busy:
			if parent == "/root" or parent == scene:
				continue
			if path.begins_with(parent + "/"):
				return true
		return false

	## A node the scene tree gained or lost, as a record keeps it: {added,
	## path, parent (its parent's path), msec}; empty for the agent's, the
	## app's, or a node the engine keeps inside another.
	static func scene_event(agent: Node, reader: Object, node: Node, added: bool) -> Dictionary:
		var parent := node.get_parent()
		if parent == null or agent.is_ancestor_of(node) or node == agent:
			return {}
		if not parent.get_children().has(node):
			return {}
		var layer := node
		while layer != null:
			if reader.is_app_layer(layer):
				return {}
			layer = layer.get_parent()
		return {"added": added, "path": str(node.get_path()), "parent": str(parent.get_path()), "msec": Time.get_ticks_msec()}

	static func without_digits(text: String) -> String:
		var out := ""
		for ch in text:
			if not (ch >= "0" and ch <= "9"):
				out += ch
		return out


## What a timeline with verify reads between its presses: Godot's hover and
## the nodes shown, so a path that sets out knows the panel the cursor's last
## hover opened; and what changes on its own while no verified press is
## pending and the cursor rests (a clock, a counter, traffic the game spawns),
## which every record takes as live or busy: kept in the input handler's
## dictionaries, so what one timeline learnt holds for the rest of the run.
## Looked at as each frame or tick begins and after each move a path makes.
class Tracker:
	var _agent: Node
	var _reader: Object
	var _hover: Object
	## The timeline's records, whose phases say whether a press is pending.
	var _records: Array
	## Where the timeline's cursor is now, in the game's view.
	var _cursor: Callable
	## The nodes and entries shown as the last look read them, and the nodes
	## as they were just before the latest hover began (null before any).
	var _shown_last := {}
	var _entries_last := {}
	var _shown_at_hover: Variant = null
	## Where the cursor was at the last look, when it came to rest there, and
	## when that look was, on the timeline's clock.
	var _cursor_last := Vector2.ZERO
	var _rest_from := 0
	var _last_at := 0
	## Entry ids whose text or state changed in place, and the paths of
	## parents whose children came or went, while nothing was pending and the
	## cursor rested: the run's, which this timeline adds to.
	var live: Dictionary
	var busy: Dictionary

	func _init(agent: Node, reader: Object, at: int, records: Array, cursor: Callable, run_live: Dictionary, run_busy: Dictionary) -> void:
		_agent = agent
		_reader = reader
		_records = records
		_cursor = cursor
		live = run_live
		busy = run_busy
		_hover = Path.Hover.new(agent, reader, at)
		var screen := Screen.read(agent, reader)
		_shown_last = screen["shown"]
		_entries_last = screen["entries"]
		_cursor_last = cursor.call()
		_rest_from = at
		_last_at = at
		var tree := agent.get_tree()
		tree.node_added.connect(_on_node_added)
		tree.node_removed.connect(_on_node_removed)

	## Takes off the tree's signals.
	func release() -> void:
		var tree := _agent.get_tree()
		if tree.node_added.is_connected(_on_node_added):
			tree.node_added.disconnect(_on_node_added)
		if tree.node_removed.is_connected(_on_node_removed):
			tree.node_removed.disconnect(_on_node_removed)

	func look(at: int) -> void:
		# A hover begins when Godot hovers a Control of the game's; the
		# tooltip taking the hover for a moment is not one.
		for change in _hover.look(at):
			if change[1] and not Screen.in_tooltip(change[0]):
				_shown_at_hover = _shown_last
				break
		var cursor: Vector2 = _cursor.call()
		if cursor != _cursor_last:
			_cursor_last = cursor
			_rest_from = at
		var screen := Screen.read(_agent, _reader)
		if not _pending():
			var rested := at - _rest_from >= BASELINE_MS
			for id in screen["entries"]:
				var old: Variant = _entries_last.get(id)
				if old == null:
					continue
				var was := [str(old["text"]), str(old.get("state", ""))]
				var entry: Dictionary = screen["entries"][id]
				var is_now := [str(entry["text"]), str(entry.get("state", ""))]
				if was == is_now:
					continue
				# While the cursor moves, only a change of digits (a clock, a
				# counter, a bar's value) is the game's own: a hover rewrites
				# words.
				if rested or (Screen.without_digits(was[0]) == Screen.without_digits(is_now[0]) and Screen.without_digits(was[1]) == Screen.without_digits(is_now[1])):
					live[id] = true
		_shown_last = screen["shown"]
		_entries_last = screen["entries"]
		_last_at = at

	## Whether a verified press is between its press and its settling.
	func _pending() -> bool:
		for record: Object in _records:
			if record.phase in ["before", "after", "shooting"]:
				return true
		return false

	## Whether what changes now is the game's own: no verified press pending,
	## and the cursor at rest BASELINE_MS by `at`.
	func _quiet(at: int) -> bool:
		return at - _rest_from >= BASELINE_MS and not _pending()

	func _on_node_added(node: Node) -> void:
		_note_node(node, true)

	func _on_node_removed(node: Node) -> void:
		_note_node(node, false)

	## A node that came or went between looks makes its parent busy when the
	## cursor has not moved since the last look and that look was quiet.
	func _note_node(node: Node, added: bool) -> void:
		var cursor: Vector2 = _cursor.call()
		if cursor != _cursor_last or not _quiet(_last_at):
			return
		var event := Screen.scene_event(_agent, _reader, node, added)
		if not event.is_empty():
			busy[event["parent"]] = true

	## What a press toward `target` is about, as its path sets out: the panel
	## the last hover opened when the target is in it, else the target's own
	## panel. {node, path, class, text, names, found, texts, rect, from} with
	## `from` hover or target; empty when there is neither.
	func selection(target: Node) -> Dictionary:
		var now: Dictionary = Screen.read(_agent, _reader)["shown"]
		var picked: Node = null
		var from := "target"
		if _shown_at_hover != null and target != null:
			var opened := []
			for id in now:
				if not (_shown_at_hover as Dictionary).has(id):
					opened.append(now[id])
			for node: Node in Screen.outermost(opened):
				if (node == target or node.is_ancestor_of(target)) and not Screen.texts_under(node, _reader, true).is_empty():
					picked = node
					from = "hover"
		if picked == null and target != null:
			picked = Screen.panel_of(target, _reader)
		if picked == null:
			return {}
		var texts := Screen.texts_under(picked, _reader, true)
		var out := Screen.brief(picked, texts)
		var found := Screen.found_names(texts)
		out["node"] = picked
		out["found"] = found
		out["names"] = Screen.names(texts)
		out["texts"] = texts
		out["from"] = from
		var rect: Variant = Screen.view_rect(picked, _reader)
		if rect != null:
			out["rect"] = rect
		return out


## The before-and-after record of one press. The input handler calls `begin`
## as the cursor comes to rest, `take_before` just before the press,
## `pressed` as it goes in, `begin_after` once the button or key is up, and
## `settle` on every look after until it answers true; `release` takes off
## whatever is still connected when the timeline stops first.
class Record:
	var step := 0
	var kind := ""
	var pictures := false
	var phase := "idle"
	## When the baseline began, on the timeline's clock.
	var began := 0
	var facts := {}
	## The timeline's Tracker, whose live and busy this record takes too.
	var tracker: Object = null
	var _agent: Node
	var _reader: Object
	var _baseline := {}
	var _before := {}
	var _live := {}
	var _busy := {}
	var _baseline_msec := 0
	var _before_msec := 0
	var _press_msec := 0
	var _after_began := 0
	var _last_change := -1
	var _last_sig := 0
	var _scene_events := []
	var _scene_seen := 0
	var _scene_path := ""
	var _lines: Lines = null
	## What Godot logs reaches `_lines` through this (Codec.log_forwarder).
	var _lines_heard: Object = null
	var _watched: Control = null
	var _watches := []
	var _emitted := []
	var _focus_before := ""
	## The panel the press came from, by path: the game may free it after.
	var _source_path := ""
	var _source_texts := PackedStringArray()
	var _pressed_text := ""
	var _pressed_path := ""
	var _picture_before: Variant = null
	var _picture_after: Variant = null
	var _shooting := 0

	func _init(agent: Node, reader: Object, step_number: int, step_kind: String, asked: Dictionary) -> void:
		_agent = agent
		_reader = reader
		step = step_number
		kind = step_kind
		pictures = bool(asked.get("pictures", false))

	## The baseline begins: the screen as the cursor comes to rest, and the
	## scene tree's changes and the game's log from here on.
	func begin(at: int) -> void:
		if phase != "idle":
			return
		phase = "baseline"
		began = at
		_baseline_msec = Time.get_ticks_msec()
		_baseline = Screen.read(_agent, _reader)
		var tree := _agent.get_tree()
		tree.node_added.connect(_on_node_added)
		tree.node_removed.connect(_on_node_removed)
		_scene_path = tree.current_scene.scene_file_path if tree.current_scene != null else ""
		_lines = Lines.new()
		_lines_heard = Codec.log_forwarder(_lines)
		Codec.listen(_lines_heard)

	## The screen at the press: what is live, what the press goes to and comes
	## from, and the selection checked against what is shown now. `pressed` is
	## the control the press goes to, `selection` what a path set out for,
	## `missed` why no Control takes a mouse press at the cursor.
	func take_before(pressed: Control, selection: Dictionary, at: int, missed: String = "") -> void:
		if phase == "idle":
			begin(at)
		phase = "before"
		_before_msec = Time.get_ticks_msec()
		var now := Screen.read(_agent, _reader)
		for id in now["entries"]:
			var old: Variant = (_baseline["entries"] as Dictionary).get(id)
			var entry: Dictionary = now["entries"][id]
			if old != null and (str(old["text"]) != str(entry["text"]) or str(old.get("state", "")) != str(entry.get("state", ""))):
				_live[id] = true
		for id in now["shown"]:
			if not (_baseline["shown"] as Dictionary).has(id):
				_live[id] = true
		for id in _baseline["shown"]:
			if not (now["shown"] as Dictionary).has(id):
				_live[id] = true
		for event in _scene_events:
			_busy[event["parent"]] = true
		if tracker != null:
			_live.merge(tracker.live)
			_busy.merge(tracker.busy)
		_scene_seen = _scene_events.size()
		now["sig"] = Screen.signature(now["entries"], now["shown"], _live)
		_before = now
		_last_sig = now["sig"]
		var focus := _agent.get_viewport().gui_get_focus_owner()
		_focus_before = str(focus.get_path()) if focus != null else ""
		var record := {"panels": Screen.panels(now["shown"], _reader)}
		var time: Object = _agent.handler("time")
		if time != null:
			record["at"] = time.stamp()
		if pressed != null:
			_pressed_text = str(_reader.ui_text(pressed))
			_pressed_path = str(pressed.get_path())
			record["pressed"] = Screen.brief(pressed, PackedStringArray([_pressed_text]) if not _pressed_text.is_empty() else PackedStringArray())
			var source := Screen.panel_of(pressed, _reader)
			if source != null:
				_source_path = str(source.get_path())
				_source_texts = Screen.texts_under(source, _reader, true)
				record["source"] = Screen.brief(source, _source_texts)
			_watch(pressed)
		elif not missed.is_empty():
			record["no_control"] = missed
		var hovered := Path.Hover.new(_agent, _reader, at).hovered()
		if hovered != null:
			record["hovered"] = str(hovered.get_path())
		if not _focus_before.is_empty():
			record["focus"] = _focus_before
		if not selection.is_empty():
			var shown := {"path": selection["path"], "class": selection["class"], "from": selection["from"]}
			if selection.has("text"):
				shown["text"] = selection["text"]
			if not (selection["names"] as PackedStringArray).is_empty():
				shown["names"] = selection["names"]
			record["selection"] = shown
			_check_switched(selection, pressed, now["shown"])
		facts["before"] = record
		if pictures:
			_shoot(true)

	## Whether the before picture asked for is in.
	func before_ready() -> bool:
		return not pictures or _picture_before != null

	func pressed() -> void:
		_press_msec = Time.get_ticks_msec()

	func begin_after(at: int) -> void:
		phase = "after"
		_after_began = at

	## One look after the press: true once the screen has settled, or the
	## window ran out, and the record is whole.
	func settle(at: int) -> bool:
		if phase == "done":
			return true
		if phase == "shooting":
			if _picture_after == null:
				return false
			_finish(at)
			return true
		var now := Screen.read(_agent, _reader, _live)
		var moved := false
		for index in range(_scene_seen, _scene_events.size()):
			if not Screen.churn(_scene_events[index], _busy, _agent):
				moved = true
		_scene_seen = _scene_events.size()
		if int(now["sig"]) != _last_sig or moved:
			_last_sig = now["sig"]
			_last_change = at
		var settled := _last_change >= 0 and at - _last_change >= SETTLE_QUIET_MS
		if not settled and at - _after_began < SETTLE_MOST_MS:
			return false
		facts["settled"] = settled
		facts["settle_ms"] = at - _after_began
		facts["changing"] = _last_change >= 0
		if pictures:
			phase = "shooting"
			_shoot(false)
			return false
		_finish(at)
		return true

	## Takes off the logger, the watches and the tree's signals.
	func release() -> void:
		if _lines != null:
			Codec.stop_listening(_lines_heard)
			_lines_heard = null
			_lines = null
		var tree := _agent.get_tree()
		if tree.node_added.is_connected(_on_node_added):
			tree.node_added.disconnect(_on_node_added)
		if tree.node_removed.is_connected(_on_node_removed):
			tree.node_removed.disconnect(_on_node_removed)
		for watch in _watches:
			if is_instance_valid(watch[0]) and (watch[0] as Object).is_connected(watch[1], watch[2]):
				(watch[0] as Object).disconnect(watch[1], watch[2])
		_watches.clear()

	func _finish(at: int) -> void:
		var after_screen := Screen.read(_agent, _reader, _live)
		var lines: Array = _lines.taken() if _lines != null else []
		release()
		phase = "done"
		var after := {"settled": facts.get("settled", false), "settle_ms": facts.get("settle_ms", at - _after_began)}
		# Not settled: still changing when the window ran out, or never changed.
		if not after["settled"]:
			after["changing"] = facts.get("changing", false)
		facts.erase("settled")
		facts.erase("settle_ms")
		facts.erase("changing")
		var time: Object = _agent.handler("time")
		if time != null:
			after["at"] = time.stamp()
		# What the player could see change, and what changed only in the game.
		var seen := false
		var unseen := false
		# Text and state.
		var added := []
		var removed := []
		var altered := []
		var live := []
		var before_entries: Dictionary = _before["entries"]
		var after_entries: Dictionary = after_screen["entries"]
		for id in after_entries:
			var entry: Dictionary = after_entries[id]
			var old: Variant = before_entries.get(id)
			var said := _said(entry)
			if old == null:
				if _live.has(id):
					live.append({"path": entry["path"], "after": said})
				else:
					added.append({"path": entry["path"], "text": said})
			elif _said(old) != said:
				# Something that also changes on its own: listed apart, before
				# and after, and not the press's.
				if _live.has(id):
					live.append({"path": entry["path"], "before": _said(old), "after": said})
				else:
					altered.append({"path": entry["path"], "before": _said(old), "after": said})
		for id in before_entries:
			if not after_entries.has(id) and not _live.has(id):
				removed.append({"path": before_entries[id]["path"], "text": _said(before_entries[id])})
		_put_list(after, "added", added)
		_put_list(after, "removed", removed)
		_put_list(after, "changed", altered)
		_put_list(after, "live", live)
		seen = seen or not (added.is_empty() and removed.is_empty() and altered.is_empty())
		# Controls and windows shown or hidden, the panels among them.
		var appeared := []
		var went := []
		for id in after_screen["shown"]:
			if not (_before["shown"] as Dictionary).has(id) and not _live.has(id):
				appeared.append(after_screen["shown"][id])
		for id in _before["shown"]:
			if not (after_screen["shown"] as Dictionary).has(id) and not _live.has(id):
				went.append(_before["shown"][id])
		var opened := []
		var dialog := []
		for node: Node in Screen.outermost(appeared):
			var texts := Screen.texts_under(node, _reader, true)
			if not texts.is_empty():
				opened.append(Screen.brief(node, texts))
				dialog.append(node)
		_put_list(after, "opened", opened)
		var closed := []
		for node: Node in Screen.outermost(went.filter(func(node: Variant) -> bool: return is_instance_valid(node))):
			closed.append({"path": str(node.get_path()), "class": Codec.type_name(node)})
		_put_list(after, "closed", closed)
		if not appeared.is_empty() or not went.is_empty():
			after["shown"] = appeared.size()
			after["hidden"] = went.size()
			seen = true
		# The scene tree.
		var scene := {}
		var gained := []
		var lost := []
		var churn := 0
		for event in _scene_events:
			if int(event["msec"]) < _press_msec:
				continue
			if Screen.churn(event, _busy, _agent):
				churn += 1
				continue
			(gained if event["added"] else lost).append(event["path"])
		_put_list(scene, "added", gained)
		_put_list(scene, "removed", lost)
		if churn > 0:
			scene["churn"] = churn
		var tree := _agent.get_tree()
		var scene_now: String = tree.current_scene.scene_file_path if tree.current_scene != null else ""
		if scene_now != _scene_path:
			scene["scene"] = scene_now
		if not scene.is_empty():
			after["scene"] = scene
		seen = seen or scene.has("scene")
		unseen = unseen or not gained.is_empty() or not lost.is_empty()
		# The pressed control's signals: those the game connected to, and those
		# of its own class or script that went to nobody.
		var connected := []
		var unconnected := PackedStringArray()
		for emitted in _emitted:
			if int(emitted["connections"]) > 0:
				connected.append(emitted)
			elif not ClassDB.class_has_signal("Container", emitted["signal"]):
				# A Control's or a Container's own bookkeeping (layout, drawing,
				# focus, hover) is no press's; the rest of its class's signals
				# and its script's are.
				unconnected.append(emitted["signal"])
		_put_list(after, "signals", connected)
		if not unconnected.is_empty():
			after["unconnected"] = unconnected
		unseen = unseen or not connected.is_empty()
		# The focus.
		var focus := _agent.get_viewport().gui_get_focus_owner()
		var focus_now := str(focus.get_path()) if focus != null else ""
		if focus_now != _focus_before:
			after["focus"] = {"from": _focus_before, "to": focus_now}
			# A control taking the focus as it is clicked is the engine's doing.
			if focus_now != _pressed_path:
				seen = true
		# The log, from the press on.
		var printed := false
		var logged := []
		for line in lines:
			if int(line["msec"]) < _press_msec:
				printed = printed or (int(line["msec"]) >= _baseline_msec and not bool(line["error"]))
				continue
			logged.append(line)
		var log_counts := false
		for line in logged:
			if bool(line["error"]) or not printed:
				log_counts = true
		if not logged.is_empty():
			var shown_lines := []
			for line in logged.slice(0, LIST_MOST):
				var entry := {"text": line["text"]}
				if bool(line["error"]):
					entry["error"] = true
				shown_lines.append(entry)
			after["log"] = shown_lines
			if logged.size() > LIST_MOST:
				after["log_more"] = logged.size() - LIST_MOST
		unseen = unseen or log_counts
		# The pictures, side by side, and whether they differ.
		if pictures:
			_put_pictures(after)
			if after.get("picture_changed", false):
				seen = true
		facts["after"] = after
		# Exits the press made.
		var exits: Object = _agent.handler("exits")
		var handed := []
		if exits != null and exits.has_method("captured_since"):
			handed = exits.captured_since(_press_msec)
		if not handed.is_empty():
			facts["exits"] = handed.slice(0, LIST_MOST)
		var flags := PackedStringArray()
		if facts.has("panel_switched"):
			flags.append("panel_switched")
		if not seen and not unseen and handed.is_empty():
			flags.append("no_change")
		elif not seen and not handed.is_empty():
			flags.append("exit_only")
		_check_names(dialog)
		if facts.has("names_differ"):
			flags.append("names_differ")
		facts["flags"] = flags
		facts["step"] = step
		facts["kind"] = kind

	## What an entry says, as a diff reads it: its text, and its state.
	static func _said(entry: Dictionary) -> String:
		var text := str(entry["text"]).left(TEXT_MOST)
		if entry.has("state"):
			return "%s [%s]" % [text, entry["state"]] if not text.is_empty() else str(entry["state"])
		return text

	static func _put_list(into: Dictionary, key: String, items: Array) -> void:
		if items.is_empty():
			return
		into[key] = items.slice(0, LIST_MOST)
		if items.size() > LIST_MOST:
			into[key + "_more"] = items.size() - LIST_MOST

	## The selection a path set out for, against what is shown in its place at
	## the press (`shown`, the shown nodes now): `panel_switched` on positive
	## evidence of another item there, `selection_gone` when nothing is.
	func _check_switched(selection: Dictionary, pressed: Control, shown: Dictionary) -> void:
		var set_out := {"path": selection["path"]}
		if selection.has("text"):
			set_out["text"] = selection["text"]
		if not (selection["names"] as PackedStringArray).is_empty():
			set_out["names"] = selection["names"]
		var place := _place_of(selection, shown)
		if place == null:
			facts["selection_gone"] = set_out
			return
		var texts := Screen.texts_under(place, _reader, true)
		var found := Screen.found_names(texts)
		var at_press := Screen.brief(place, texts)
		var names := Screen.names(texts)
		if not names.is_empty():
			at_press["names"] = names
		var reason := ""
		var set_found: Array = selection["found"]
		var set_texts: PackedStringArray = selection["texts"]
		if not set_found.is_empty() and not found.is_empty():
			# The item a panel is about is the first name it reads.
			if not Screen.same_name(set_found[0], found[0]):
				reason = "names"
		elif set_found.is_empty() and found.is_empty() and not set_texts.is_empty() and not texts.is_empty():
			var heading := Screen.without_digits(set_texts[0])
			var still := false
			for text in texts:
				if Screen.without_digits(text) == heading:
					still = true
					break
			if not still:
				reason = "heading"
		if reason.is_empty() and selection["from"] == "target" and pressed != null:
			var landed := Screen.panel_of(pressed, _reader)
			if landed != null and landed != place and not place.is_ancestor_of(landed) and not landed.is_ancestor_of(place):
				reason = "elsewhere"
				var landed_texts := Screen.texts_under(landed, _reader, true)
				at_press = Screen.brief(landed, landed_texts)
		if reason.is_empty():
			return
		facts["panel_switched"] = {"reason": reason, "set_out": set_out, "at_press": at_press}

	## What is in the selection's place now: the selection while it shows,
	## else the node shown at its path, else the outermost panel holding text
	## over the middle of where it was; null when none is.
	func _place_of(selection: Dictionary, shown: Dictionary) -> Node:
		var node: Variant = selection["node"]
		if Screen.showing(node):
			return node
		var named := _agent.get_tree().root.get_node_or_null(NodePath(str(selection["path"])))
		if named != null and Screen.showing(named) and shown.has(named.get_instance_id()):
			return named
		if selection.has("rect"):
			return Screen.panel_at(selection["rect"], shown, _reader)
		return null

	## The names in the dialog the press opened (the panels that opened that
	## hold a button the player can press), against the panel it came from
	## and the pressed control's text.
	func _check_names(opened: Array) -> void:
		var texts := PackedStringArray()
		var paths := []
		for node: Node in opened:
			if not Screen.holds_button(node):
				continue
			texts.append_array(Screen.texts_under(node, _reader, false))
			paths.append(str(node.get_path()))
		if paths.is_empty():
			return
		var found := Screen.found_names(texts)
		var source := "\n".join(_source_texts) + "\n" + _pressed_text
		var missing := Screen.missing_from(found, source)
		if missing.is_empty():
			return
		var out := {"names": missing, "dialog": paths}
		if not _source_path.is_empty():
			out["source"] = _source_path
			var source_names := Screen.names(_source_texts)
			if not source_names.is_empty():
				out["source_names"] = source_names
		facts["names_differ"] = out

	## Watches every signal of the control the press goes to, until the
	## record ends.
	func _watch(control: Control) -> void:
		_watched = control
		for described in control.get_signal_list():
			var name := str(described["name"])
			var callable := _heard.bind(name)
			control.connect(name, callable)
			_watches.append([control, name, callable])

	## One emission of the pressed control: kept once with the connections the
	## game made to that signal (a script's), the agent's own left out.
	func _heard(a0: Variant = Codec.UNSET, a1: Variant = Codec.UNSET, a2: Variant = Codec.UNSET, a3: Variant = Codec.UNSET, a4: Variant = Codec.UNSET, a5: Variant = Codec.UNSET, a6: Variant = Codec.UNSET, a7: Variant = Codec.UNSET, a8: Variant = Codec.UNSET, a9: Variant = Codec.UNSET) -> void:
		var args := Codec.given([a0, a1, a2, a3, a4, a5, a6, a7, a8, a9])
		var name: String = args.pop_back()
		if not is_instance_valid(_watched) or Time.get_ticks_msec() < _press_msec or _press_msec == 0:
			return
		for emitted in _emitted:
			if emitted["signal"] == name:
				return
		var connections := 0
		for connection in _watched.get_signal_connection_list(name):
			var target: Object = (connection["callable"] as Callable).get_object()
			if target == null or target == self or target is Record:
				continue
			if target.get_script() != null and not (target is Node and _reader.is_app_layer(target)):
				connections += 1
		_emitted.append({"signal": name, "connections": connections})

	func _on_node_added(node: Node) -> void:
		_note_node(node, true)

	func _on_node_removed(node: Node) -> void:
		_note_node(node, false)

	## A node the scene tree gained or lost, unless it is the agent's, the
	## app's, or a node the engine keeps inside another.
	func _note_node(node: Node, added: bool) -> void:
		var event := Screen.scene_event(_agent, _reader, node, added)
		if not event.is_empty():
			_scene_events.append(event)

	## Takes the frame before (`first`) or after, as the picture handler does.
	func _shoot(first: bool) -> void:
		var handler: Object = _agent.handler("see")
		var picture: Variant = null
		if handler == null:
			picture = {"missing": "This game has no picture handler staged."}
		else:
			_shooting += 1
			picture = await handler.screenshot(PICTURE_SIDE)
			_shooting -= 1
		if first:
			_picture_before = picture
		else:
			_picture_after = picture

	## The before and after frames side by side as one picture, and how much
	## of the frame changed; or why there are none.
	func _put_pictures(after: Dictionary) -> void:
		var images := []
		for picture: Variant in [_picture_before, _picture_after]:
			if picture is Dictionary and (picture as Dictionary).has("image"):
				var image := Image.new()
				var bytes := Marshalls.base64_to_raw(str(picture["image"]))
				var loaded := image.load_jpg_from_buffer(bytes) if str(picture.get("mime", "")) == "image/jpeg" else image.load_png_from_buffer(bytes)
				if loaded == OK:
					images.append(image)
					continue
			var why := "the picture handler drew no frame"
			if picture is Dictionary and (picture as Dictionary).has("missing"):
				why = str(picture["missing"])
			elif picture is Dictionary and (picture as Dictionary).has(FAILURE_KEY):
				why = str((picture[FAILURE_KEY] as Dictionary).get("message", why))
			facts["pictures_missing"] = why
			return
		var before: Image = images[0]
		var later: Image = images[1]
		if before.get_size() == later.get_size():
			var share := _difference(before, later)
			after["picture_diff"] = snappedf(share, 0.0001)
			after["picture_changed"] = share > PICTURE_CHANGED_SHARE
		var gap := 8
		var both := Image.create(before.get_width() + gap + later.get_width(), maxi(before.get_height(), later.get_height()), false, Image.FORMAT_RGB8)
		both.fill(Color(1, 1, 1))
		before.convert(Image.FORMAT_RGB8)
		later.convert(Image.FORMAT_RGB8)
		both.blit_rect(before, Rect2i(Vector2i.ZERO, before.get_size()), Vector2i.ZERO)
		both.blit_rect(later, Rect2i(Vector2i.ZERO, later.get_size()), Vector2i(before.get_width() + gap, 0))
		var encoded: Variant = _agent.handler("see").encode(both, 0)
		if encoded is Dictionary and (encoded as Dictionary).has("image"):
			encoded["before_at"] = _picture_before.get("at")
			encoded["after_at"] = _picture_after.get("at")
			facts["pictures"] = encoded

	## The share of PICTURE_GRID x PICTURE_GRID cells where two frames of one
	## size differ past PICTURE_CELL_TOLERANCE in a channel.
	static func _difference(a: Image, b: Image) -> float:
		var differ := 0
		var width := a.get_width()
		var height := a.get_height()
		for row in PICTURE_GRID:
			var y := mini(height - 1, int((row + 0.5) * height / PICTURE_GRID))
			for column in PICTURE_GRID:
				var x := mini(width - 1, int((column + 0.5) * width / PICTURE_GRID))
				var one := a.get_pixel(x, y)
				var two := b.get_pixel(x, y)
				if absf(one.r - two.r) > PICTURE_CELL_TOLERANCE or absf(one.g - two.g) > PICTURE_CELL_TOLERANCE or absf(one.b - two.b) > PICTURE_CELL_TOLERANCE:
					differ += 1
		return float(differ) / float(PICTURE_GRID * PICTURE_GRID)


## The game's log for one record: each line and error, with when it came.
## Godot may log from any thread, so lines are kept under a lock.
class Lines:
	extends RefCounted

	const MOST := 200
	var _lines := []
	var _lock := Mutex.new()

	func log_message(message: String, error: bool) -> void:
		_keep(message.strip_edges(), error)

	func log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, _error_type: int, _script_backtraces: Array) -> void:
		var said := rationale if not rationale.is_empty() else code
		_keep("%s (%s:%d)" % [said.strip_edges(), file, line], true)

	func _keep(text: String, error: bool) -> void:
		if text.is_empty():
			return
		_lock.lock()
		if _lines.size() < MOST:
			_lines.append({"text": text.left(300), "error": error, "msec": Time.get_ticks_msec()})
		_lock.unlock()

	func taken() -> Array:
		_lock.lock()
		var out := _lines.duplicate()
		_lock.unlock()
		return out
