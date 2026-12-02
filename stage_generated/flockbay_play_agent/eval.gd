extends RefCounted

## GDScript run in the live game for an agent, so reading an engine value, a
## raycast or a navigation query needs no probe script written into the
## creator's project: an `expression`, or `code` that is the body of
## `func run(node):`, compiled at runtime and never written anywhere.
##
## Both are GDScript, not Godot's Expression class: measured on 4.7.2, an
## Expression reaches neither the engine singletons (Engine, Performance,
## PhysicsServer3D) nor a class's static methods
## (PhysicsRayQueryParameters3D.create), and GDScript reaches both. `node` is
## the node asked for, the current scene by default; the snippet names it
## (`node.get_world_3d()`), since it runs in an object of its own.
##
## A snippet is often written the way a node's own script is, and is taken that
## way rather than refused:
##   - A method of the node's engine class called by name is a function of the
##     snippet's object that calls it on the node: `get_tree()`,
##     `get_node("Player")`, `get_viewport()`, `add_child(x)`. `$Path` and
##     `%Unique` read as `get_node(^"Path")` and `get_node(^"%Unique")`. A
##     property is still reached through node (`node.position`), and an error
##     that names a property or method the node has says so.
##   - An expression may end in a comment or a `;`, may start with `return`,
##     and may be several statements, which run as code.
##   - An expression, and code with no `return` at its top level, answer the
##     value of their last statement when it is an expression. A method call
##     there is made through CALL_FUNCTION, so a void method answers null where
##     `return` before it would not compile on a typed receiver or would stop
##     on an untyped one; a call to one of GDScript's own void functions
##     (print(), push_error()) stays a statement.
##   - Indentation is read as Godot reads it (a tab counts four columns) and
##     written again in spaces only, so a snippet that mixes tabs and spaces
##     compiles. The level the snippet's lines share is taken off; a first line
##     whose indentation was lost or doubled in copying is put at the level the
##     lines after it imply; a line inside a multi-line string is left as it is.
##
## The script takes a path under `res://stage_generated/`, unique to the run
## and the call, that is never written: Play keeps that folder out of the
## game's GDScript warnings, and a game that raises warnings to errors would
## otherwise refuse to compile `var x = 1`. A Logger collects what Godot says
## while it compiles and runs, and every error on that path comes back with its
## line in the snippet. An error that stops the snippet (a call on null, a bad
## index) answers runtime_error; one Godot logs while the snippet carries on (a
## get_node that found nothing, the game's own push_error) comes back in
## `errors` beside what the snippet returned. A snippet that awaits is awaited
## for `wait_ms`; one still running then carries on in the game, unread, like
## a method flockbay_game_call awaits.

const TOPIC := "eval"
const Codec := preload("codec.gd")
const HEAD := "extends RefCounted\n\n\nfunc run(node):\n"
## The lines before the snippet's first, so its line N is the script's N + this.
const HEAD_LINES := 4
const PATH_FORMAT := "res://stage_generated/flockbay_play_agent/flockbay_eval_%d_%d.gd"
const WAIT_DEFAULT_MS := 20000
const WAIT_MOST_MS := 300000
## The most characters of Godot text a value too large for one answer is shown as.
const TEXT_LIMIT := 4000
## The JSON values one moment of the game takes in an answer.
const STAMP_VALUES := 5
## The columns the snippet's body is indented by inside run(node), and the
## columns Godot counts a tab as.
const INDENT := 4
const TAB_COLUMNS := 4
## The snippet object's member that holds the node its forwarding functions call.
const NODE_MEMBER := "_flockbay_node"
## A name called bare: not after a dot or inside a longer name, followed by
## its arguments.
const CALLED_PATTERN := "(?<![.\\w])([A-Za-z_][A-Za-z0-9_]*)\\s*\\("
## The function the snippet's last method call is made through, and the member
## it sets when that call could not be made. An object's callv says when its
## method is missing or takes other arguments, a void method answers null, and
## a coroutine is awaited; a built-in value's method is called through a
## Callable. A call on null or a freed object stops the snippet as the call
## itself would have, in the words GDScript uses.
const CALL_FUNCTION := "_flockbay_call"
const CALL_STOPPED := "_flockbay_call_stopped"
const CALL_SOURCE := """var _flockbay_call_stopped := false
func _flockbay_call(receiver, method: StringName, arguments: Array):
    if typeof(receiver) == TYPE_OBJECT and is_instance_valid(receiver):
        return await receiver.callv(method, arguments)
    if typeof(receiver) == TYPE_NIL or typeof(receiver) == TYPE_OBJECT:
        _flockbay_call_stopped = true
        push_error("Invalid call. Nonexistent function '%s' in base '%s'." % [method, "Nil" if typeof(receiver) == TYPE_NIL else "previously freed"])
        return null
    var callable := Callable.create(receiver, method)
    if not callable.is_valid():
        _flockbay_call_stopped = true
        push_error("Invalid call. Nonexistent function '%s' in base '%s'." % [method, type_string(typeof(receiver))])
        return null
    return callable.callv(arguments)
"""
## Words that begin a statement rather than an expression.
const STATEMENT_WORDS := ["var", "const", "if", "elif", "else", "for", "while", "match", "pass", "break",
	"continue", "breakpoint", "return", "assert", "signal", "enum", "static", "class", "class_name", "extends"]
## Words after which a `%` begins a unique node's name rather than a remainder.
const OPERAND_WORDS := ["return", "and", "or", "not", "in", "if", "elif", "else", "while", "await", "when", "match", "assert", "is", "as"]
## GDScript's own functions that return nothing: `return` before a call to one
## does not compile.
const VOID_FUNCTIONS := ["print", "print_rich", "print_verbose", "printerr", "printraw", "prints", "printt",
	"print_debug", "print_stack", "push_error", "push_warning", "seed", "randomize"]

var _agent: Node
var _count := 0
## The methods a forwarding function may be written for, by engine class.
var _forwardable := {}
var _called := RegEx.create_from_string(CALLED_PATTERN)


func _init(agent: Node) -> void:
	_agent = agent


func handle(verb: String, params: Dictionary) -> Variant:
	match verb:
		"run":
			return await run(params)
	return _agent.failure("unknown_method", "The running game evaluates with run, not '%s'." % verb)


## Compiles and runs the snippet, and answers `{node, returned,
## returned_type, returned_cut?, awaited_ms?, errors?, at}`. `errors` is what
## Godot logged while the snippet ran on past it: `[{line?, message}]`.
func run(params: Dictionary) -> Variant:
	var expression := str(params.get("expression", "")).strip_edges() if params.get("expression") != null else ""
	var code := str(params.get("code", "")) if params.get("code") != null else ""
	if expression.is_empty() == code.strip_edges().is_empty():
		return _agent.failure("bad_request", "Pass expression (one GDScript expression, such as \"Engine.get_frames_drawn()\") or code (the body of func run(node), which may await and returns a value), one of them.")
	var reader: Object = _agent.handler("tree")
	var tree := _agent.get_tree()
	var node: Node = tree.current_scene if tree.current_scene != null else tree.root
	var asked := str(params.get("node", "")).strip_edges() if params.get("node") != null else ""
	if not asked.is_empty():
		if reader == null:
			return _agent.failure("unknown_method", "This game has no tree handler staged, so it cannot find a node. Press Play again.")
		var found: Variant = reader.resolve_node(asked)
		if Codec.is_error(found):
			var body: Dictionary = Codec.error_body(found)
			return _agent.failure(str(body["code"]), str(body["message"]))
		node = found
	var what := "expression" if not expression.is_empty() else "code"
	var built := body_of(expression if what == "expression" else code, what == "expression")
	var lines: PackedInt32Array = built["lines"]
	var script := GDScript.new()
	script.source_code = HEAD + str(built["text"]) + _tail_for(node, str(built["text"]))
	_count += 1
	var path := PATH_FORMAT % [OS.get_process_id(), _count]
	script.resource_path = path
	var heard := Heard.new(path, HEAD_LINES + lines.size())
	var listening := Codec.log_forwarder(heard)
	Codec.listen(listening)
	var compiled := script.reload()
	if compiled != OK:
		Codec.stop_listening(listening)
		return _agent.failure("parse_error", "Your %s did not compile, so nothing ran:%s" % [what, _errors_words(heard.take(), what, lines, node)])
	var started := Time.get_ticks_msec()
	var wait_ms := clampi(int(params.get("wait_ms", WAIT_DEFAULT_MS)), 0, WAIT_MOST_MS)
	# A typed Callable's callv answers a coroutine's GDScriptFunctionState as
	# its value, where an untyped call stops at it as a call made without
	# await; the state's `completed` carries what the snippet finally returns.
	var instance: Object = script.new()
	instance.set(NODE_MEMBER, node)
	var returned: Variant = Callable(instance, "run").callv([node])
	var awaited := false
	if returned is Object and is_instance_valid(returned) and (returned as Object).get_class() == "GDScriptFunctionState":
		awaited = true
		var completion := Completion.new()
		(returned as Object).connect("completed", completion.take, CONNECT_ONE_SHOT)
		# A snippet stopped by an error after an await never completes: the
		# error is its answer, as soon as Godot reports it.
		while not completion.done and not heard.stopped() and Time.get_ticks_msec() - started < wait_ms:
			await tree.process_frame
		if not completion.done and not heard.stopped():
			Codec.stop_listening(listening)
			var words := "Your code is still running after %.1f s, so what it returns is not read; it carries on in the game. Ask again with a longer wait_seconds, or read what it changes with flockbay_game_get." % ((Time.get_ticks_msec() - started) / 1000.0)
			if tree.paused:
				words += " The game is paused, which holds its timers and anything else that stops while paused."
			return _agent.failure("still_running", words)
		returned = completion.value
	Codec.stop_listening(listening)
	var stopped := heard.stopped() or bool(instance.get(CALL_STOPPED))
	var errors := heard.take()
	if stopped:
		return _agent.failure("runtime_error", "Your %s stopped on an error, so what it returned is not its answer:%s" % [what, _errors_words(errors, what, lines, node)])
	var scene := tree.current_scene
	var reply := {"node": str(node.get_path()) if is_instance_valid(node) else asked, "returned_type": type_string(typeof(returned)) if not (returned is Object) else (Codec.type_name(returned) if is_instance_valid(returned) else "null")}
	if awaited:
		reply["awaited_ms"] = Time.get_ticks_msec() - started
	if not errors.is_empty():
		reply["errors"] = _errors_list(errors, lines)
	var value: Variant = Codec.to_json(returned, scene)
	var size: Array = Codec.json_size(value)
	var most_values := int(params.get("answer_values", 0))
	var most_depth := int(params.get("answer_depth", 0))
	var values_left: int = most_values - int(Codec.json_size(reply)[0]) - 3 - STAMP_VALUES
	if (most_values > 0 and int(size[0]) > values_left) or (most_depth > 0 and 1 + int(size[1]) > most_depth):
		var text := var_to_str(returned)
		value = text.left(TEXT_LIMIT) + ("…" if text.length() > TEXT_LIMIT else "")
		reply["returned_cut"] = true
	reply["returned"] = value
	return reply


## The snippet as the body of run(node): `{text, lines, mode}`, with `lines`
## the snippet line each body line came from (1-based) and `mode` "expression"
## when an expression is returned whole, else "code". The steps are the
## module's list above, in order: `$` and `%` shorthand, `;` between
## statements, a leading `return` and trailing `;` of an expression, `return`
## before an expression or code's last expression (a comment after it stays a
## comment), and the indentation. No step adds or removes a line, other than
## `;` splitting one, so each body line keeps the snippet line it came from.
func body_of(source: String, as_expression: bool) -> Dictionary:
	var text := _shorthand(source.replace("\r\n", "\n").replace("\r", "\n"))
	var rows: Array[Dictionary] = []
	var number := 0
	for line in text.split("\n"):
		number += 1
		rows.append({"text": line, "from": number})
	rows = _split_semicolons(rows)
	var scanned := _scan(rows)
	var statements := _statements(scanned)
	if as_expression and not statements.is_empty():
		var first: Dictionary = scanned[int(statements[0]["first"])]
		var opening := _lead(str(first["text"]))
		var after := str(first["text"]).substr(opening.length())
		if _starts_with_word(after, "return"):
			first["text"] = opening + after.substr("return".length()).lstrip(" \t")
			scanned = _scan(scanned)
			statements = _statements(scanned)
	if as_expression and not statements.is_empty():
		var last: Dictionary = scanned[int(statements[-1]["last"])]
		var kept := str(last["code"]).rstrip(" \t")
		while kept.ends_with(";"):
			kept = kept.left(kept.length() - 1).rstrip(" \t")
		if kept.length() < str(last["code"]).rstrip(" \t").length():
			var comment := str(last["comment"])
			last["text"] = kept + (" " + comment if not comment.is_empty() else "")
			scanned = _scan(scanned)
			statements = _statements(scanned)
	var mode := "code"
	if as_expression and statements.size() <= 1 and (statements.is_empty() or not (bool(statements[0]["statement"]) or bool(statements[0]["opener"]))):
		mode = "expression"
		if statements.is_empty():
			scanned = _scan([{"text": "return null", "from": 1}])
			statements = _statements(scanned)
	var levels := _levels(statements)
	if not (mode == "expression" and statements.is_empty()):
		_return_last(scanned, statements, levels, mode == "expression")
	var out := PackedStringArray()
	var from := PackedInt32Array()
	var first_start := int(statements[0]["first"]) if not statements.is_empty() else -1
	for index in scanned.size():
		var row: Dictionary = scanned[index]
		var line := str(row["text"])
		from.append(int(row["from"]))
		if bool(row["in_string"]):
			out.append(line)
			continue
		if line.strip_edges().is_empty():
			out.append("")
			continue
		var lead := _lead(line)
		var width := int(levels["first"]) if index == first_start else _columns(lead)
		out.append(" ".repeat(INDENT + maxi(0, width - int(levels["base"]))) + line.substr(lead.length()))
	return {"text": "\n".join(out) + "\n", "lines": from, "mode": mode}


## `$Path` and `%Unique` written out as `get_node(^"Path")` calls, outside
## strings and comments. A `%` is a remainder after a value (a name, a number,
## a string, a closing bracket) and a unique node's name anywhere else, as
## Godot's parser reads it.
static func _shorthand(source: String) -> String:
	var out := ""
	var quote := ""
	var depth := 0
	var after_value := false
	var i := 0
	var n := source.length()
	while i < n:
		var c := source[i]
		if not quote.is_empty():
			if c == "\\" and i + 1 < n:
				out += source.substr(i, 2)
				i += 2
				continue
			if source.substr(i, quote.length()) == quote:
				out += quote
				i += quote.length()
				quote = ""
				after_value = true
				continue
			if c == "\n" and quote.length() == 1:
				quote = ""
			out += c
			i += 1
			continue
		if c == "#":
			var end := source.find("\n", i)
			if end < 0:
				end = n
			out += source.substr(i, end - i)
			i = end
			continue
		if c == "\"" or c == "'":
			quote = c.repeat(3) if source.substr(i, 3) == c.repeat(3) else c
			out += quote
			i += quote.length()
			continue
		if c == "$" or (c == "%" and not after_value):
			var found := _node_path_at(source, i + 1 if c == "$" else i, c == "$")
			if not found.is_empty():
				out += "get_node(^\"%s\")" % str(found[0]).c_escape()
				i = int(found[1])
				after_value = true
				continue
		if _is_name_character(c):
			var start := i
			while i < n and _is_name_character(source[i]):
				i += 1
			var word := source.substr(start, i - start)
			out += word
			after_value = not OPERAND_WORDS.has(word)
			continue
		if c in "([{":
			depth += 1
		elif c in ")]}":
			depth = maxi(0, depth - 1)
		if c in ")]}":
			after_value = true
		elif c == "\n":
			if depth == 0:
				after_value = false
		elif c != " " and c != "\t":
			after_value = false
		out += c
		i += 1
	return out


## The node path a `$` or `%` shorthand at `from` spells, as Godot's parser
## reads one (an optional leading `/` after `$`, then names or quoted names
## joined by `/`, each may start with `%`), and the index after it; empty
## when none is there.
static func _node_path_at(source: String, from: int, dollar: bool) -> Array:
	var i := from
	var n := source.length()
	var path := ""
	if dollar and i < n and source[i] == "/":
		path += "/"
		i += 1
	while true:
		if i < n and source[i] == "%":
			path += "%"
			i += 1
		if i < n and (source[i] == "\"" or source[i] == "'"):
			var end := source.find(source[i], i + 1)
			if end < 0 or source.substr(i + 1, end - i - 1).contains("\n"):
				return []
			path += source.substr(i + 1, end - i - 1)
			i = end + 1
		else:
			var start := i
			while i < n and _is_name_character(source[i]):
				i += 1
			if i == start:
				return []
			path += source.substr(start, i - start)
		if i < n and source[i] == "/":
			path += "/"
			i += 1
			continue
		break
	return [path, i]


static func _is_name_character(c: String) -> bool:
	return (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c == "_" or c.unicode_at(0) > 127


static func _starts_with_word(text: String, word: String) -> bool:
	return text.begins_with(word) and (text.length() == word.length() or not _is_name_character(text[word.length()]))


## Each row as GDScript reads it: whether it begins inside a multi-line string,
## inside brackets or after a line ending in a backslash; its code with the
## comment taken off; the comment; the positions of `;` at bracket depth 0; and
## whether a `:` or an assignment stands at depth 0.
static func _scan(rows: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var depth := 0
	var quote := ""
	var continued := false
	for given in rows:
		var raw := str(given["text"])
		var row := {
			"text": raw, "from": given["from"], "in_string": not quote.is_empty(), "depth": depth,
			"continued": continued, "semicolons": [], "colon": false, "assign": false,
		}
		var code_end := raw.length()
		var i := 0
		while i < raw.length():
			var c := raw[i]
			if not quote.is_empty():
				if c == "\\":
					i += 2
					continue
				if raw.substr(i, quote.length()) == quote:
					i += quote.length()
					quote = ""
					continue
				i += 1
				continue
			if c == "#":
				code_end = i
				break
			if c == "\"" or c == "'":
				quote = c.repeat(3) if raw.substr(i, 3) == c.repeat(3) else c
				i += quote.length()
				continue
			if c in "([{":
				depth += 1
			elif c in ")]}":
				depth = maxi(0, depth - 1)
			elif depth == 0:
				if c == ";":
					(row["semicolons"] as Array).append(i)
				elif c == ":":
					row["colon"] = true
				elif c == "=" and _assigns(raw, i):
					row["assign"] = true
			i += 1
		# A string in one quote ends with its line, as Godot reports it.
		if quote.length() == 1:
			quote = ""
		var code := raw.left(code_end)
		row["code"] = code
		row["comment"] = raw.substr(code_end)
		continued = quote.is_empty() and code.rstrip(" \t").ends_with("\\")
		out.append(row)
	return out


## Whether the `=` at `at` assigns (`=`, `+=`, `:=`, `<<=`), not compares
## (`==`, `!=`, `<=`, `>=`).
static func _assigns(text: String, at: int) -> bool:
	if at + 1 < text.length() and text[at + 1] == "=":
		return false
	var before := text[at - 1] if at > 0 else ""
	if before == "=" or before == "!":
		return false
	if before == "<" or before == ">":
		return at > 1 and text[at - 2] == before
	return true


## A row holding several statements at depth 0, split into one row each at its
## `;`s, so the last statement is one GDScript can return. A row with a `:` at
## depth 0 keeps its `;`s: `if x: a(); b()` holds both calls in its block.
static func _split_semicolons(rows: Array[Dictionary]) -> Array[Dictionary]:
	var scanned := _scan(rows)
	var out: Array[Dictionary] = []
	for row in scanned:
		var marks: Array = row["semicolons"]
		if marks.is_empty() or bool(row["colon"]) or bool(row["in_string"]):
			out.append({"text": row["text"], "from": row["from"]})
			continue
		var code := str(row["code"])
		var lead := _lead(code)
		var pieces := PackedStringArray()
		var begin := 0
		for mark in marks:
			pieces.append(code.substr(begin, int(mark) - begin))
			begin = int(mark) + 1
		pieces.append(code.substr(begin))
		var kept := PackedStringArray()
		for piece in pieces:
			if not piece.strip_edges().is_empty():
				kept.append(piece.strip_edges())
		if kept.is_empty():
			out.append({"text": lead + str(row["comment"]), "from": row["from"]})
			continue
		var comment := str(row["comment"])
		for index in kept.size():
			var tail := (" " + comment) if index == kept.size() - 1 and not comment.is_empty() else ""
			out.append({"text": lead + kept[index] + tail, "from": row["from"]})
	return out


## The snippet's statements, in order: `{first, last, width, opener,
## statement}`, the rows it spans, the columns its first row is indented by,
## whether it opens a block (it ends in `:`), and whether it is a statement
## rather than an expression (a keyword such as var or for, an annotation, a
## named func, or an assignment).
static func _statements(scanned: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for index in scanned.size():
		var row: Dictionary = scanned[index]
		var starts: bool = not bool(row["in_string"]) and int(row["depth"]) == 0 and not bool(row["continued"]) \
			and not str(row["code"]).strip_edges().is_empty()
		var carries_on: bool = bool(row["in_string"]) or int(row["depth"]) > 0 or bool(row["continued"])
		if starts:
			var words := str(row["code"]).strip_edges()
			var at := 0
			while at < words.length() and _is_name_character(words[at]):
				at += 1
			var first_word := words.left(at)
			var named_func := first_word == "func" and not words.substr(at).lstrip(" \t").begins_with("(")
			out.append({
				"first": index, "last": index, "width": _columns(_lead(str(row["text"]))),
				"opener": false,
				"statement": STATEMENT_WORDS.has(first_word) or words.begins_with("@") or named_func or bool(row["assign"]),
			})
		elif carries_on and not out.is_empty():
			out[-1]["last"] = index
			if bool(row["assign"]):
				out[-1]["statement"] = true
		else:
			continue
		out[-1]["opener"] = str(row["code"]).strip_edges().ends_with(":")
	return out


## The base level the snippet's statements are written at, in columns, and the
## level its first statement is put at. A first line copied without its
## indentation, or with too much, is put where the lines after it say it was:
## at the level they come back to, or above its own block when it opens one.
static func _levels(statements: Array[Dictionary]) -> Dictionary:
	if statements.is_empty():
		return {"base": 0, "first": 0}
	var own := int(statements[0]["width"])
	if statements.size() == 1:
		return {"base": own, "first": own}
	var lowest := -1
	for index in range(1, statements.size()):
		var width := int(statements[index]["width"])
		lowest = width if lowest < 0 else mini(lowest, width)
	var first := lowest
	if bool(statements[0]["opener"]):
		var block := int(statements[1]["width"])
		if block > lowest:
			first = lowest
		elif own < block:
			first = own
		else:
			first = 0
	return {"base": first, "first": first}


## Makes the snippet's last statement answer its value: always for an
## expression (`forced`), and for code that has no `return` at its own level
## when the statement is an expression at that level. How it returns is
## `_returning`'s; a statement that has no value to return is left as it is.
func _return_last(scanned: Array[Dictionary], statements: Array[Dictionary], levels: Dictionary, forced: bool) -> void:
	if statements.is_empty():
		return
	var base := int(levels["base"])
	var typed := {}
	var declared := RegEx.create_from_string("^var\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*:")
	for index in statements.size():
		var statement: Dictionary = statements[index]
		var words := str(scanned[int(statement["first"])]["code"]).strip_edges()
		var width := int(levels["first"]) if index == 0 else int(statement["width"])
		if not forced and width == base and _starts_with_word(words, "return"):
			return
		var match := declared.search(words)
		if match != null:
			typed[match.get_string(1)] = true
	var last: Dictionary = statements[-1]
	var last_width := int(levels["first"]) if statements.size() == 1 else int(last["width"])
	if not forced and (last_width != base or bool(last["statement"]) or bool(last["opener"])):
		return
	var first_row: Dictionary = scanned[int(last["first"])]
	var last_row: Dictionary = scanned[int(last["last"])]
	var lead := _lead(str(first_row["code"]))
	var joined := ""
	for index in range(int(last["first"]), int(last["last"]) + 1):
		joined += ("\n" if index > int(last["first"]) else "") + str(scanned[index]["code"])
	var expression := joined.strip_edges()
	if _starts_with_word(expression, "return"):
		return
	var how := _returning(expression, typed)
	if how.is_empty():
		return
	var first_code := str(first_row["code"])
	var first_comment := str(first_row["comment"])
	if how == "return":
		first_row["text"] = lead + "return " + str(first_row["text"]).substr(lead.length())
		return
	# `R.m(args)` as `return await _flockbay_call(R, &"m", [args])`, its opening
	# and closing written in place, so every line stays where it was.
	var chain := _chain(expression)
	var open := lead.length() + int(chain["open"])
	if open >= first_code.length():
		first_row["text"] = lead + "return " + str(first_row["text"]).substr(lead.length())
		return
	var receiver := expression.left(int(chain["dot"]))
	var method: String = chain["names"][-1]
	var opened := "%sreturn await %s(%s, &\"%s\", [" % [lead, CALL_FUNCTION, receiver, method]
	if int(last["first"]) == int(last["last"]):
		var inside := first_code.rstrip(" \t")
		first_row["text"] = opened + inside.substr(open + 1, inside.length() - open - 2) + "])" + (" " + first_comment if not first_comment.is_empty() else "")
		return
	first_row["text"] = opened + first_code.substr(open + 1) + first_comment
	var last_code := str(last_row["code"]).rstrip(" \t")
	var last_comment := str(last_row["comment"])
	last_row["text"] = last_code.left(last_code.length() - 1) + "])" + (" " + last_comment if not last_comment.is_empty() else "")


## How an expression answers its value: "return" to write `return` before it,
## "call" to make its last method call through CALL_FUNCTION, or "" to leave
## it a statement. Anything but a call is a value. A call of a function by name
## is returned unless it is one of GDScript's own that return nothing; a static
## method of an engine class is returned unless the class declares it void. A
## method call on any other receiver goes through CALL_FUNCTION: GDScript
## refuses to compile `return` before a void method of a typed receiver and
## stops at run time on one of an untyped receiver, where callv answers null
## for it, and the call is made either way.
static func _returning(expression: String, typed: Dictionary) -> String:
	if not expression.ends_with(")") or _starts_with_word(expression, "await"):
		return "return"
	var chain := _chain(expression)
	if chain.is_empty():
		return "return"
	var root := str(chain["root"])
	var names: Array = chain["names"]
	if names.size() == 1:
		return "" if VOID_FUNCTIONS.has(root) else "return"
	if not bool(chain["root_called"]) and names.size() == 2 and int(chain["calls"]) == 1 and not typed.has(root) \
			and ClassDB.class_exists(root) and not Engine.has_singleton(root):
		return "" if _void_method(root, str(names[1])) else "return"
	return "call"


## An expression read as a chain of names, calls and indexes from one root
## name that ends in a call: `{root, root_called, calls, names, dot, open}`,
## with `dot` the index of the `.` before the last name (-1 for a call by
## name) and `open` the index of the last call's `(`; empty when it is
## anything else.
static func _chain(expression: String) -> Dictionary:
	var i := 0
	var n := expression.length()
	var names := []
	var calls := 0
	var root_called := false
	var expect_name := true
	var dot := -1
	var open := -1
	var last_called := false
	var name_end := -1
	while i < n:
		var c := expression[i]
		if expect_name:
			var start := i
			while i < n and _is_name_character(expression[i]):
				i += 1
			if i == start or (expression[start] >= "0" and expression[start] <= "9"):
				return {}
			names.append(expression.substr(start, i - start))
			expect_name = false
			last_called = false
			name_end = i
			continue
		if c == ".":
			expect_name = true
			dot = i
			i += 1
			continue
		if c == "(" or c == "[":
			var closing := _closing(expression, i)
			if closing < 0:
				return {}
			if c == "(":
				calls += 1
				open = i
				last_called = true
				if names.size() == 1 and calls == 1:
					root_called = true
			else:
				last_called = false
			i = closing + 1
			continue
		return {}
	# The last call is of the last name, as in a.b(), not a.b[0]().
	if expect_name or names.is_empty() or not last_called or open != name_end:
		return {}
	return {"root": names[0], "root_called": root_called, "calls": calls, "names": names, "dot": dot if names.size() > 1 else -1, "open": open}


## The index of the bracket that closes the one at `at`, strings skipped; -1
## when it is not closed.
static func _closing(text: String, at: int) -> int:
	var depth := 0
	var quote := ""
	var i := at
	while i < text.length():
		var c := text[i]
		if not quote.is_empty():
			if c == "\\":
				i += 2
				continue
			if c == quote:
				quote = ""
			i += 1
			continue
		if c == "\"" or c == "'":
			quote = c
		elif c in "([{":
			depth += 1
		elif c in ")]}":
			depth -= 1
			if depth == 0:
				return i
		i += 1
	return -1


## Whether an engine class's method returns nothing.
static func _void_method(class_named: String, method: String) -> bool:
	for info in ClassDB.class_get_method_list(class_named):
		if str(info["name"]) == method:
			var answer: Dictionary = info["return"]
			return int(answer["type"]) == TYPE_NIL and (int(answer["usage"]) & PROPERTY_USAGE_NIL_IS_VARIANT) == 0
	return false


## What follows the snippet in its script: the node it was given, CALL_SOURCE,
## and a forwarding function for each name the snippet calls bare (`name(`,
## not after a `.`) that is a method of the node's engine class, inherited
## ones too, and not one the snippet's own object (a RefCounted) has. Each
## calls that method on the node with the arguments it was given. Only the
## names called are written, so the script compiles as fast as the snippet
## does: every method of a Button written out took 40 ms on 4.7.2.
func _tail_for(node: Object, body: String) -> String:
	return _tail(node.get_class() if is_instance_valid(node) else "Node", body)


func _tail(class_named: String, body: String) -> String:
	var out := "\n\nvar %s: Object\n" % NODE_MEMBER + CALL_SOURCE
	var methods := _forwardable_for(class_named)
	var written := {}
	for found in _called.search_all(body):
		var method := found.get_string(1)
		if methods.has(method) and not written.has(method):
			written[method] = true
			out += "func %s(...arguments): return %s.callv(&\"%s\", arguments)\n" % [method, NODE_MEMBER, method]
	return out


## Every method of an engine class a forwarding function may be written for.
func _forwardable_for(class_named: String) -> Dictionary:
	if _forwardable.has(class_named):
		return _forwardable[class_named]
	var methods := {}
	for info in ClassDB.class_get_method_list(class_named):
		var method := str(info["name"])
		if method == "run" or method.begins_with("_") or not method.is_valid_identifier():
			continue
		if ClassDB.class_has_method("RefCounted", method):
			continue
		methods[method] = true
	_forwardable[class_named] = methods
	return methods


## The tabs and spaces a line starts with.
static func _lead(line: String) -> String:
	return line.left(line.length() - line.lstrip(" \t").length())


## How many columns Godot counts leading whitespace as: a tab is TAB_COLUMNS.
static func _columns(lead: String) -> int:
	var columns := 0
	for c in lead:
		columns += TAB_COLUMNS if c == "\t" else 1
	return columns


## The snippet's line an error of the script is on, or -1 when it is on none.
static func _snippet_line(error: Dictionary, lines: PackedInt32Array) -> int:
	var body_line := int(error["line"]) - HEAD_LINES
	if body_line < 1 or body_line > lines.size():
		return -1
	return lines[body_line - 1]


## Each error in words, with its line in the snippet, and what to write for an
## error that comes from writing the snippet as a node's own script.
static func _errors_words(errors: Array, what: String, lines: PackedInt32Array, node: Node) -> String:
	var out := ""
	for error in errors:
		var line := _snippet_line(error, lines)
		var where := (" line %d of your %s" % [line, what]) if line >= 1 else ""
		out += "\n -%s: %s%s" % [where, error["message"], _hint(str(error["message"]), node)]
	return out


## The errors logged while the snippet ran on, as the answer gives them.
static func _errors_list(errors: Array, lines: PackedInt32Array) -> Array:
	var out := []
	for error in errors:
		var entry := {"message": error["message"]}
		var line := _snippet_line(error, lines)
		if line >= 1:
			entry["line"] = line
		out.append(entry)
	return out


## What to write instead, for an error that names a method or property the
## snippet's own object lacks: the node is reached as node.
static func _hint(message: String, node: Node) -> String:
	var function := _between(message, "Function \"", "()\" not found in base self")
	if not function.is_empty():
		if is_instance_valid(node) and node.has_method(function):
			return " The code runs in an object of its own: call it on the node, node.%s()." % function
		return " The code runs in an object of its own: reach the node's methods and properties through node, such as node.get_child_count()."
	var identifier := _between(message, "Identifier \"", "\" not declared in the current scope")
	if not identifier.is_empty() and is_instance_valid(node) and identifier in node:
		return " The code runs in an object of its own: read it on the node, node.%s." % identifier
	return ""


static func _between(text: String, before: String, after: String) -> String:
	var start := text.find(before)
	if start < 0:
		return ""
	start += before.length()
	var end := text.find(after, start)
	return text.substr(start, end - start) if end > start else ""


## What Godot reports about one snippet while it is installed: errors whose
## file, or a frame of whose backtrace, is the snippet's path, each on the
## line of the snippet's own code it came from (a forwarding function's error
## is on the line that called it). An error stops the snippet when it is a
## script error in run itself; any other is logged while it carries on. Godot
## may log from any thread, so collection is locked. `_log_error`'s arguments
## are Godot 4.7.2's.
class Heard:
	extends RefCounted

	var _path := ""
	## The script's last line that is the snippet's; below it are the
	## forwarding functions.
	var _last_line := 0
	var _mutex := Mutex.new()
	var _errors: Array[Dictionary] = []
	var _stopped := false

	func _init(path: String, last_line: int) -> void:
		_path = path
		_last_line = last_line

	func log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, script_backtraces: Array) -> void:
		if error_type == Codec.ERROR_TYPE_WARNING:
			return
		var ours := file == _path
		var at := line if ours and line <= _last_line else -1
		for backtrace in script_backtraces:
			if at >= 0:
				break
			for index in backtrace.get_frame_count():
				if backtrace.get_frame_file(index) != _path:
					continue
				ours = true
				if backtrace.get_frame_line(index) <= _last_line:
					at = backtrace.get_frame_line(index)
					break
		if not ours:
			return
		var message := code if rationale.is_empty() else rationale
		_mutex.lock()
		_errors.append({"line": at, "message": message.trim_prefix("Parse Error: ")})
		# A script error in run itself stops it. So does Object.callv refusing
		# the snippet's last call (a missing method, the wrong arguments): the
		# call was not made, as GDScript would not have made it.
		var innermost: String = script_backtraces[0].get_frame_function(0) if not script_backtraces.is_empty() and script_backtraces[0].get_frame_count() > 0 else ""
		if (error_type == Codec.ERROR_TYPE_SCRIPT and file == _path and function == "run") or (function == "callv" and innermost == CALL_FUNCTION):
			_stopped = true
		_mutex.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass

	func stopped() -> bool:
		_mutex.lock()
		var out := _stopped
		_mutex.unlock()
		return out

	func take() -> Array[Dictionary]:
		_mutex.lock()
		var out := _errors.duplicate()
		_errors.clear()
		_mutex.unlock()
		return out


class Completion:
	extends RefCounted

	var done := false
	var value: Variant = null

	func take(returned: Variant) -> void:
		done = true
		value = returned
