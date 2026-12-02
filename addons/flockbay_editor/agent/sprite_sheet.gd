@tool
extends RefCounted
## A sprite sheet read from its pixels alone, keyed, and cut into frames, for
## `sprite.gd`: what its background is, where its frame cells are, the frames
## an animation takes from them, and a picture that shows both at full size.
## Nothing here asks the editor anything, so it runs the same in a headless
## Godot.
##
## The background is what surrounds the art on the sheet's border: real
## transparency, one flat colour, or the two colours of a checkerboard an image
## tool painted in where transparency should be. It is keyed by flooding in
## from the border through pixels of those colours (four-way, so it never slips
## through a diagonal outline), so a colour inside the art that matches the
## background, closed off by an outline, stays. A pocket of background the art
## encloses is keyed too when it shows both checkerboard colours or a saturated
## key colour, which a part of the art does not; the caller can key every
## pocket or none. Background blended into the art's edge (anti-aliasing,
## compression ringing) is keyed with it, up to four pixels deep, and so are
## flecks of a few pixels near its colours that touch no art. Keyed pixels
## become fully transparent black, and the sheet's own pixels are copied,
## never resampled.
##
## Cells come from the gaps in the art: rows of the sheet that hold no art
## split it into bands, and columns of a band that hold none split it into
## cells. A small detached piece (a slash, a dust puff) joins its neighbour's
## cell. A caller that sees the cells came out wrong cuts by an even grid of
## columns and rows instead, or names several cells as one frame.

const FbUtil := preload("util.gd")
const FbPaths := preload("paths.gd")

## A pixel this transparent or more is background on any sheet.
const ALPHA_CLEAR := 8
## Border colours this close (largest channel difference, 0-255) are one colour.
const BORDER_MERGE := 24
## A border colour is part of the background when it is at least this share of the border.
const PALETTE_SHARE := 0.1
## The background colours must cover this share of the border, or the sheet has no flat background.
const COVER_NEEDED := 0.75
## The bounds of how far a pixel may be from a background colour and still be background.
const TOLERANCE_LOWEST := 10
const TOLERANCE_HIGHEST := 48
## A pixel of the art's edge this many tolerances from the background, or from
## a blend of it and the art behind, is background blended into the edge, and
## is keyed with it; to this many pixels deep.
const EDGE_FACTOR := 2
const EDGE_PASSES := 4
## A piece of art this small, every pixel of it within two edge distances of a
## background colour, is a fleck compression left, and is keyed.
const FLECK_MOST := 4
## The four neighbours, as steps.
const STEPS := [[-1, 0], [1, 0], [0, -1], [0, 1]]
## Each checkerboard colour is at least this share of a pocket the art encloses, when the pocket is background.
const CHECKER_SHARE := 0.15
## A flat background colour at least this saturated is a key colour no art uses.
const KEY_SATURATION := 0.5
## A piece of art smaller than this share of the largest piece is a speck: it never
## makes a band or a cell of its own.
const SPECK_SHARE := 0.02
## A cell with less art than this share of its band's middle cell joins its nearest neighbour.
const FRAGMENT_SHARE := 0.2
## A band this much shorter than the middle band, with as little art, joins its nearest band.
const THIN_BAND_SHARE := 0.25
## The longest edge Godot imports a texture at.
const TEXTURE_LONGEST := 16384
## The most pixels a sheet is read at: its masks and labels are held whole in
## the editor while it is cut.
const MOST_PIXELS := 4096 * 4096

## What the picture shows transparency as: a colour no background is keyed to.
const MATTE := Color8(255, 0, 255)
## The box drawn round each cell, and the panels' surround.
const BOX := Color8(0, 255, 255)
const SURROUND := Color8(24, 24, 28)
## What a sheet with real transparency is shown on.
const SHEET_GROUND := Color8(128, 128, 128)
## Each panel of the picture is scaled up by whole pixels until its long edge is near this.
const LOOK_EDGE := 1200
const LOOK_MOST_SCALE := 8
const GAP := 4

## Digits and "+" in a 3x5 grid, top row first, three bits a row.
const GLYPHS := {
	"0": [7, 5, 5, 5, 7], "1": [2, 6, 2, 2, 7], "2": [7, 1, 7, 4, 7], "3": [7, 1, 7, 1, 7],
	"4": [5, 5, 7, 1, 1], "5": [7, 4, 7, 1, 7], "6": [7, 4, 7, 5, 7], "7": [7, 1, 1, 1, 1],
	"8": [7, 5, 7, 5, 7], "9": [7, 5, 7, 1, 7], "+": [0, 2, 7, 2, 0],
}


## The sheet at `source` as an RGBA8 Image: a res:// path in the game, or the
## absolute path of a picture on this computer (one the creator attached).
## An Image or a failure.
static func load_sheet(source: String) -> Variant:
	var given := source.strip_edges().replace("\\", "/")
	var file := given
	if given.begins_with("res://") or given.begins_with("uid://") or not given.is_absolute_path():
		var path: Variant = FbPaths.to_project_path(given)
		if FbUtil.is_error(path):
			return path
		file = ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(file):
		return FbUtil.error("not_found", "There is no file at %s." % source)
	var image := Image.load_from_file(file)
	if image == null or image.is_empty():
		return FbUtil.error("not_a_picture", "Godot could not read %s as a picture (PNG, JPG, WebP, BMP or TGA)." % source)
	if image.get_width() * image.get_height() > MOST_PIXELS:
		return FbUtil.error("too_large", "%s is %d x %d px. A sheet is read up to %d pixels in all (4096 x 4096): crop it into smaller sheets and give them together." % [source, image.get_width(), image.get_height(), MOST_PIXELS])
	if image.is_compressed():
		image.decompress()
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	return image


## Keys the sheet's background to transparency: `{keyed: Image, fg:
## PackedByteArray (1 for art), background: {kind, colours, tolerance, square,
## keyed, pockets_keyed, pockets_kept, pocket_pixels_kept, edge_keyed}}`.
## `pockets` is "auto", "all" or "none": which enclosed pockets of background
## are keyed.
static func key(image: Image, pockets: String) -> Dictionary:
	var w := image.get_width()
	var h := image.get_height()
	var n := w * h
	var data := image.get_data()
	var border := _border(w, h)
	var report := {
		"kind": "", "colours": [], "tolerance": 0, "square": 0, "keyed": 0,
		"pockets_keyed": 0, "pockets_kept": 0, "pocket_pixels_kept": 0, "edge_keyed": 0,
	}
	var bg := PackedByteArray()
	bg.resize(n)
	var clear_on_border := 0
	for i in border:
		if data[i * 4 + 3] <= ALPHA_CLEAR:
			clear_on_border += 1
	if clear_on_border * 2 >= border.size():
		report["kind"] = "alpha"
		for i in n:
			if data[i * 4 + 3] <= ALPHA_CLEAR:
				bg[i] = 1
		return _keyed(image, data, bg, report)

	var palette := _palette(data, border, w)
	report["kind"] = palette["kind"]
	report["colours"] = palette["hex"]
	report["tolerance"] = palette["tolerance"]
	report["square"] = palette["square"]
	if palette["kind"] == "none":
		for i in n:
			if data[i * 4 + 3] <= ALPHA_CLEAR:
				bg[i] = 1
		return _keyed(image, data, bg, report)

	var colours: PackedInt32Array = palette["rgb"]
	var count := colours.size() / 3
	var tol: int = palette["tolerance"]
	# like: 1 for a pixel of a background colour (or clear); nearest: which colour, 1-based, 0 for clear.
	var like := PackedByteArray()
	like.resize(n)
	var nearest := PackedByteArray()
	nearest.resize(n)
	for i in n:
		var p := i * 4
		if data[p + 3] <= ALPHA_CLEAR:
			like[i] = 1
			continue
		var r: int = data[p]
		var g: int = data[p + 1]
		var b: int = data[p + 2]
		var best := 256
		var which := 0
		for c in count:
			var d := maxi(absi(r - colours[c * 3]), maxi(absi(g - colours[c * 3 + 1]), absi(b - colours[c * 3 + 2])))
			if d < best:
				best = d
				which = c
		if best <= tol:
			like[i] = 1
			nearest[i] = which + 1

	# The background: everything of its colours the border reaches.
	var stack := PackedInt32Array()
	stack.resize(n)
	var top := 0
	for i in border:
		if like[i] == 1 and bg[i] == 0:
			bg[i] = 1
			stack[top] = i
			top += 1
	top = _flood(stack, top, like, bg, w, h, 1)

	# Pockets the art encloses.
	var mode := pockets if pockets in ["auto", "all", "none"] else "auto"
	var saturated := false
	if palette["kind"] == "solid":
		var key_colour := Color8(colours[0], colours[1], colours[2])
		saturated = key_colour.s >= KEY_SATURATION and key_colour.v >= 0.3
	var seen := bg.duplicate()
	var members := PackedInt32Array()
	members.resize(n)
	for i in n:
		if like[i] == 0 or seen[i] == 1:
			continue
		seen[i] = 1
		stack[0] = i
		var size := _flood(stack, 1, like, seen, w, h, 1, members)
		var shares := PackedInt32Array()
		shares.resize(count + 1)
		for m in size:
			shares[nearest[members[m]]] += 1
		var clear_all := shares[0] == size
		var key_it := mode == "all" or clear_all
		if mode == "auto" and not key_it:
			if palette["kind"] == "checkerboard":
				key_it = true
				for c in count:
					if shares[c + 1] < CHECKER_SHARE * size:
						key_it = false
			elif palette["kind"] == "solid":
				key_it = saturated
		if mode == "none" and not clear_all:
			key_it = false
		if key_it:
			for m in size:
				bg[members[m]] = 1
			report["pockets_keyed"] += 1
		else:
			report["pockets_kept"] += 1
			report["pocket_pixels_kept"] += size

	# Background blended into the art's edge (anti-aliasing, compression
	# ringing), up to EDGE_PASSES pixels deep.
	var loose := tol * EDGE_FACTOR
	for edge_pass in EDGE_PASSES:
		var edge := PackedInt32Array()
		for y in h:
			for x in w:
				var i := y * w + x
				if bg[i] == 1:
					continue
				if not ((x > 0 and bg[i - 1] == 1) or (x < w - 1 and bg[i + 1] == 1) or (y > 0 and bg[i - w] == 1) or (y < h - 1 and bg[i + w] == 1)):
					continue
				if _is_blend(data, bg, colours, x, y, w, h, loose):
					edge.append(i)
		for i in edge:
			bg[i] = 1
		report["edge_keyed"] += edge.size()
		if edge.is_empty():
			break

	# Flecks: a few pixels near the background's colours, cut off from the art,
	# that compression left in the background.
	var art := PackedByteArray()
	art.resize(n)
	for i in n:
		art[i] = 1 - bg[i]
	var visited := PackedByteArray()
	visited.resize(n)
	for i in n:
		if art[i] == 0 or visited[i] == 1:
			continue
		visited[i] = 1
		stack[0] = i
		var size := _flood(stack, 1, art, visited, w, h, 1, members)
		if size > FLECK_MOST:
			continue
		var faint := true
		for m in size:
			var near := false
			for c in count:
				if _distance(data, members[m] * 4, colours, c) <= loose * 2:
					near = true
			if not near:
				faint = false
				break
		if faint:
			for m in size:
				bg[members[m]] = 1
			report["edge_keyed"] += size
	return _keyed(image, data, bg, report)


## Whether the art pixel at x, y, beside the keyed background, is background
## blended into the art's edge: within `loose` of a background colour, or on
## the line from one to the art pixel behind it (the neighbour across from
## each keyed one), nearer the background. A pixel of solid art has its own
## colour behind it and never is, so the art's edge is never worn away.
static func _is_blend(data: PackedByteArray, bg: PackedByteArray, colours: PackedInt32Array, x: int, y: int, w: int, h: int, loose: int) -> bool:
	var p := (y * w + x) * 4
	var count := colours.size() / 3
	for c in count:
		if _distance(data, p, colours, c) <= loose:
			return true
	# Every keyed side with art behind it must read as a blend toward that art.
	var judged := false
	for step: Array in STEPS:
		var nx: int = x + step[0]
		var ny: int = y + step[1]
		if nx < 0 or ny < 0 or nx >= w or ny >= h or bg[ny * w + nx] == 0:
			continue
		# A side with no art behind it says nothing, so a line of art one pixel
		# wide is never taken for a blend across it.
		var bx: int = x - step[0]
		var by: int = y - step[1]
		if bx < 0 or by < 0 or bx >= w or by >= h or bg[by * w + bx] == 1:
			continue
		var q := (by * w + bx) * 4
		var toward := false
		for c in count:
			var br := colours[c * 3]
			var bgc := colours[c * 3 + 1]
			var bb := colours[c * 3 + 2]
			var ar: int = data[q] - br
			var ag: int = data[q + 1] - bgc
			var ab: int = data[q + 2] - bb
			var span := ar * ar + ag * ag + ab * ab
			if span < loose * loose:
				continue
			var t := float((data[p] - br) * ar + (data[p + 1] - bgc) * ag + (data[p + 2] - bb) * ab) / float(span)
			if t < 0.0 or t >= 0.5:
				continue
			var off := maxf(absf(data[p] - (br + t * ar)), maxf(absf(data[p + 1] - (bgc + t * ag)), absf(data[p + 2] - (bb + t * ab))))
			if off <= loose:
				toward = true
				break
		if not toward:
			return false
		judged = true
	return judged


## The keyed copy of `image` and what is art in it.
static func _keyed(image: Image, data: PackedByteArray, bg: PackedByteArray, report: Dictionary) -> Dictionary:
	var keyed_data := data.duplicate()
	var fg := PackedByteArray()
	fg.resize(bg.size())
	var keyed := 0
	for i in bg.size():
		if bg[i] == 1:
			var p := i * 4
			keyed_data[p] = 0
			keyed_data[p + 1] = 0
			keyed_data[p + 2] = 0
			keyed_data[p + 3] = 0
			keyed += 1
		else:
			fg[i] = 1
	report["keyed"] = keyed
	var out := Image.create_from_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8, keyed_data)
	return {"keyed": out, "fg": fg, "background": report}


## Floods four-way from the `top` pixels on `stack` through pixels where
## `through` is 1, marking each in `marks`; with `members`, lists each pixel
## reached there. Answers how many it reached.
static func _flood(stack: PackedInt32Array, top: int, through: PackedByteArray, marks: PackedByteArray, w: int, h: int, mark: int, members: PackedInt32Array = PackedInt32Array()) -> int:
	var listed := members.size() > 0
	var reached := 0
	while top > 0:
		top -= 1
		var i: int = stack[top]
		if listed:
			members[reached] = i
		reached += 1
		var x := i % w
		var y := i / w
		if x > 0 and through[i - 1] == 1 and marks[i - 1] == 0:
			marks[i - 1] = mark
			stack[top] = i - 1
			top += 1
		if x < w - 1 and through[i + 1] == 1 and marks[i + 1] == 0:
			marks[i + 1] = mark
			stack[top] = i + 1
			top += 1
		if y > 0 and through[i - w] == 1 and marks[i - w] == 0:
			marks[i - w] = mark
			stack[top] = i - w
			top += 1
		if y < h - 1 and through[i + w] == 1 and marks[i + w] == 0:
			marks[i + w] = mark
			stack[top] = i + w
			top += 1
	return reached


## The pixels on the sheet's outermost ring, each once.
static func _border(w: int, h: int) -> PackedInt32Array:
	var ring := PackedInt32Array()
	for x in w:
		ring.append(x)
		if h > 1:
			ring.append((h - 1) * w + x)
	for y in range(1, h - 1):
		ring.append(y * w)
		if w > 1:
			ring.append(y * w + w - 1)
	return ring


## The background colours on the border: `{kind, rgb, hex, tolerance, square}`.
## kind is "solid" (one colour), "checkerboard" (two that alternate), "colours"
## (two or more that do not), or "none" (no flat background covers the border).
## tolerance is twice the border's own spread round its colours, so a
## compressed picture's noise is background too.
static func _palette(data: PackedByteArray, border: PackedInt32Array, w: int) -> Dictionary:
	var bins := {}
	var opaque := 0
	for i in border:
		var p := i * 4
		if data[p + 3] <= ALPHA_CLEAR:
			continue
		opaque += 1
		var bin_key := ((data[p] >> 3) << 10) | ((data[p + 1] >> 3) << 5) | (data[p + 2] >> 3)
		if not bins.has(bin_key):
			bins[bin_key] = PackedInt32Array([0, 0, 0, 0])
		var bin: PackedInt32Array = bins[bin_key]
		bin[0] += 1
		bin[1] += data[p]
		bin[2] += data[p + 1]
		bin[3] += data[p + 2]
		bins[bin_key] = bin
	var ordered: Array = bins.values()
	ordered.sort_custom(func(a: PackedInt32Array, b: PackedInt32Array) -> bool: return a[0] > b[0])
	var clusters: Array[PackedInt32Array] = []
	for bin: PackedInt32Array in ordered:
		var mean := [bin[1] / bin[0], bin[2] / bin[0], bin[3] / bin[0]]
		var joined := false
		for at in clusters.size():
			var cluster: PackedInt32Array = clusters[at]
			var centre := [cluster[1] / cluster[0], cluster[2] / cluster[0], cluster[3] / cluster[0]]
			if maxi(absi(mean[0] - centre[0]), maxi(absi(mean[1] - centre[1]), absi(mean[2] - centre[2]))) <= BORDER_MERGE:
				for k in 4:
					cluster[k] += bin[k]
				clusters[at] = cluster
				joined = true
				break
		if not joined:
			clusters.append(bin.duplicate())
	var rgb := PackedInt32Array()
	var hex: Array = []
	var covered := 0
	for cluster in clusters:
		if opaque == 0 or cluster[0] < PALETTE_SHARE * opaque:
			continue
		covered += cluster[0]
		var r := cluster[1] / cluster[0]
		var g := cluster[2] / cluster[0]
		var b := cluster[3] / cluster[0]
		rgb.append_array([r, g, b])
		hex.append("#" + Color8(r, g, b).to_html(false))
	var answer := {"kind": "none", "rgb": rgb, "hex": hex, "tolerance": 0, "square": 0}
	if rgb.is_empty() or covered < COVER_NEEDED * opaque:
		answer["rgb"] = PackedInt32Array()
		answer["hex"] = []
		return answer
	var count := rgb.size() / 3

	# The border's spread round its colours: the 99th percentile distance.
	var spread := PackedInt32Array()
	spread.resize(BORDER_MERGE + 1)
	var near := 0
	for i in border:
		var which := _nearest(data, i * 4, rgb, BORDER_MERGE)
		if which > 0:
			spread[_distance(data, i * 4, rgb, which - 1)] += 1
			near += 1
	var p99 := 0
	var running := 0
	for d in spread.size():
		running += spread[d]
		if running >= 0.99 * near:
			p99 = d
			break
	answer["tolerance"] = clampi(p99 * 2 + 4, TOLERANCE_LOWEST, TOLERANCE_HIGHEST)
	if count == 1:
		answer["kind"] = "solid"
		return answer

	# Two colours that alternate along the top edge are a checkerboard; its
	# square is the middle run between changes, the first and last left out.
	var runs := PackedInt32Array()
	var run := 0
	var last := -1
	for x in w:
		var at := _nearest(data, x * 4, rgb, BORDER_MERGE)
		if at == 0:
			continue
		if at == last:
			run += 1
		else:
			if last != -1:
				runs.append(run)
			run = 1
			last = at
	if runs.size() > 2:
		var inner := runs.slice(1)
		inner.sort()
		answer["square"] = inner[inner.size() / 2]
	answer["kind"] = "checkerboard" if count == 2 and runs.size() >= 4 else "colours"
	return answer


## Which of `rgb`'s colours the opaque pixel at byte `p` is, 1-based, when it
## is within `within` of one; 0 otherwise.
static func _nearest(data: PackedByteArray, p: int, rgb: PackedInt32Array, within: int) -> int:
	if data[p + 3] <= ALPHA_CLEAR:
		return 0
	var best := 256
	var which := 0
	for c in rgb.size() / 3:
		var d := _distance(data, p, rgb, c)
		if d < best:
			best = d
			which = c + 1
	return which if best <= within else 0


## The largest channel difference between the pixel at byte `p` and colour `c` of `rgb`.
static func _distance(data: PackedByteArray, p: int, rgb: PackedInt32Array, c: int) -> int:
	return maxi(absi(data[p] - rgb[c * 3]), maxi(absi(data[p + 1] - rgb[c * 3 + 1]), absi(data[p + 2] - rgb[c * 3 + 2])))


## The frame cells of a keyed sheet. With columns and rows, the sheet's even
## grid, every slot in reading order, empty ones included, as Godot numbers a
## Sprite2D's frames. Otherwise the cells its art makes, in reading order.
## `{cells: [{slot: Rect2i, rect: Rect2i, pixels}], grid: {columns, rows,
## pitch} or {}, leftover: Vector2i, stray}`: rect is the art in the cell.
static func cells(fg: PackedByteArray, w: int, h: int, columns: int, rows: int) -> Dictionary:
	if columns > 0 and rows > 0:
		return _grid_cells(fg, w, h, columns, rows)
	return _art_cells(fg, w, h)


static func _grid_cells(fg: PackedByteArray, w: int, h: int, columns: int, rows: int) -> Dictionary:
	var cw := w / columns
	var ch := h / rows
	var found: Array = []
	for r in rows:
		for c in columns:
			var cell := _cell(fg, w, Rect2i(c * cw, r * ch, cw, ch))
			cell["row"] = r
			cell["column"] = c
			found.append(cell)
	return {"cells": found, "grid": {"columns": columns, "rows": rows, "pitch": [cw, ch]}, "leftover": Vector2i(w - cw * columns, h - ch * rows), "stray": 0}


## The art's box inside `slot`, and how many pixels of art it holds.
static func _cell(fg: PackedByteArray, w: int, slot: Rect2i) -> Dictionary:
	var x0 := slot.end.x
	var y0 := slot.end.y
	var x1 := slot.position.x
	var y1 := slot.position.y
	var pixels := 0
	for y in range(slot.position.y, slot.end.y):
		var row := y * w
		for x in range(slot.position.x, slot.end.x):
			if fg[row + x] == 1:
				pixels += 1
				x0 = mini(x0, x)
				x1 = maxi(x1, x + 1)
				y0 = mini(y0, y)
				y1 = maxi(y1, y + 1)
	var rect := Rect2i(x0, y0, x1 - x0, y1 - y0) if pixels > 0 else Rect2i(slot.position, Vector2i.ZERO)
	return {"slot": slot, "rect": rect, "pixels": pixels}


static func _art_cells(fg: PackedByteArray, w: int, h: int) -> Dictionary:
	var n := w * h
	# Pieces of art: eight-way connected, so a diagonal pixel line is one piece.
	var label := PackedInt32Array()
	label.resize(n)
	var stack := PackedInt32Array()
	stack.resize(n)
	var boxes := PackedInt32Array()  # x0, y0, x1, y1, pixels per piece
	var pieces := 0
	for start in n:
		if fg[start] == 0 or label[start] != 0:
			continue
		pieces += 1
		label[start] = pieces
		stack[0] = start
		var top := 1
		var x0 := w
		var y0 := h
		var x1 := 0
		var y1 := 0
		var pixels := 0
		while top > 0:
			top -= 1
			var i: int = stack[top]
			var x := i % w
			var y := i / w
			pixels += 1
			x0 = mini(x0, x)
			x1 = maxi(x1, x + 1)
			y0 = mini(y0, y)
			y1 = maxi(y1, y + 1)
			for dy in range(-1, 2):
				var ny := y + dy
				if ny < 0 or ny >= h:
					continue
				for dx in range(-1, 2):
					var nx := x + dx
					if nx < 0 or nx >= w:
						continue
					var j := ny * w + nx
					if fg[j] == 1 and label[j] == 0:
						label[j] = pieces
						stack[top] = j
						top += 1
		boxes.append_array([x0, y0, x1, y1, pixels])
	if pieces == 0:
		return {"cells": [], "grid": {}, "leftover": Vector2i.ZERO, "stray": 0}

	var largest := 0
	for k in pieces:
		largest = maxi(largest, boxes[k * 5 + 4])
	var speck := maxf(3.0, SPECK_SHARE * largest)

	# Bands: the vertical spans of the pieces that are not specks, merged where they overlap.
	var spans: Array = []
	for k in pieces:
		if boxes[k * 5 + 4] >= speck:
			spans.append([boxes[k * 5 + 1], boxes[k * 5 + 3]])
	var bands := _merged(spans)
	bands = _without_thin_bands(bands, boxes, pieces, speck)

	var found: Array = []
	var placed := 0
	var band_centres: Array = []
	var column_steps: Array = []
	for band: Array in bands:
		var inside: Array = []  # pieces whose middle is in the band
		for k in pieces:
			var middle := (boxes[k * 5 + 1] + boxes[k * 5 + 3]) / 2
			if middle >= band[0] and middle < band[1]:
				inside.append(k)
		var x_spans: Array = []
		for k: int in inside:
			if boxes[k * 5 + 4] >= speck:
				x_spans.append([boxes[k * 5], boxes[k * 5 + 2]])
		var columns := _merged(x_spans)
		# Art per column, then small fragments join their nearest neighbour.
		var mass := PackedInt32Array()
		mass.resize(columns.size())
		for k: int in inside:
			var cx := (boxes[k * 5] + boxes[k * 5 + 2]) / 2
			for c in columns.size():
				if cx >= columns[c][0] and cx < columns[c][1]:
					mass[c] += boxes[k * 5 + 4]
		columns = _without_fragments(columns, mass)
		var centres: Array = []
		for column: Array in columns:
			var slot := Rect2i(column[0], band[0], column[1] - column[0], band[1] - band[0])
			var cell := _cell(fg, w, slot)
			cell["row"] = band_centres.size()
			cell["column"] = centres.size()
			placed += cell["pixels"]
			found.append(cell)
			centres.append((column[0] + column[1]) / 2.0)
		for c in range(1, centres.size()):
			column_steps.append(centres[c] - centres[c - 1])
		band_centres.append((band[0] + band[1]) / 2.0)
	var all_art := 0
	for k in pieces:
		all_art += boxes[k * 5 + 4]
	return {"cells": found, "grid": _regular(band_centres, column_steps, found), "leftover": Vector2i.ZERO, "stray": all_art - placed}


## Intervals [from, to) merged where they overlap or touch, in order.
static func _merged(spans: Array) -> Array:
	spans.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var out: Array = []
	for span: Array in spans:
		if not out.is_empty() and span[0] <= out[-1][1]:
			out[-1][1] = maxi(out[-1][1], span[1])
		else:
			out.append([span[0], span[1]])
	return out


## Bands much shorter than the middle band, holding as little art, joined to
## their nearest band: a hat or a spark drawn clear of its character.
static func _without_thin_bands(bands: Array, boxes: PackedInt32Array, pieces: int, speck: float) -> Array:
	if bands.size() < 3:
		return bands
	var heights: Array = []
	var masses: Array = []
	for band: Array in bands:
		heights.append(band[1] - band[0])
		var mass := 0
		for k in pieces:
			if boxes[k * 5 + 4] >= speck and boxes[k * 5 + 1] >= band[0] and boxes[k * 5 + 3] <= band[1]:
				mass += boxes[k * 5 + 4]
		masses.append(mass)
	var middle_height: float = _middle(heights)
	var middle_mass: float = _middle(masses)
	var out := bands.duplicate(true)
	var c := 0
	while c < out.size() and out.size() > 1:
		var height: int = out[c][1] - out[c][0]
		if height < THIN_BAND_SHARE * middle_height and masses[mini(c, masses.size() - 1)] < THIN_BAND_SHARE * middle_mass:
			var above: int = out[c][0] - out[c - 1][1] if c > 0 else 1 << 30
			var below: int = out[c + 1][0] - out[c][1] if c < out.size() - 1 else 1 << 30
			if above <= below:
				out[c - 1][1] = out[c][1]
			else:
				out[c + 1][0] = out[c][0]
			out.remove_at(c)
			masses.remove_at(mini(c, masses.size() - 1))
			continue
		c += 1
	return out


## Cells with less art than FRAGMENT_SHARE of the band's middle cell, joined
## to the nearest cell beside them.
static func _without_fragments(columns: Array, mass: PackedInt32Array) -> Array:
	if columns.size() < 2:
		return columns
	var middle: float = _middle(Array(mass))
	var out := columns.duplicate(true)
	var weights := Array(mass)
	var c := 0
	while c < out.size() and out.size() > 1:
		if weights[c] < FRAGMENT_SHARE * middle:
			var left: int = out[c][0] - out[c - 1][1] if c > 0 else 1 << 30
			var right: int = out[c + 1][0] - out[c][1] if c < out.size() - 1 else 1 << 30
			var into := c - 1 if left <= right else c + 1
			out[into][0] = mini(out[into][0], out[c][0])
			out[into][1] = maxi(out[into][1], out[c][1])
			weights[into] += weights[c]
			out.remove_at(c)
			weights.remove_at(c)
			c = 0
			continue
		c += 1
	return out


## The cells' spacing when they sit on an even grid: every step between
## neighbouring cells, and between bands, within a fifth of the middle step
## (or a whole number of them, for a gap). Empty when they do not.
static func _regular(band_centres: Array, column_steps: Array, found: Array) -> Dictionary:
	if found.size() < 2:
		return {}
	var band_steps: Array = []
	for b in range(1, band_centres.size()):
		band_steps.append(band_centres[b] - band_centres[b - 1])
	var pitch_x: float = _middle(column_steps) if not column_steps.is_empty() else 0.0
	var pitch_y: float = _middle(band_steps) if not band_steps.is_empty() else 0.0
	for step: float in column_steps:
		if pitch_x <= 0 or not _whole_steps(step, pitch_x):
			return {}
	for step: float in band_steps:
		if pitch_y <= 0 or not _whole_steps(step, pitch_y):
			return {}
	var left := INF
	var right := -INF
	for cell: Dictionary in found:
		var slot: Rect2i = cell["slot"]
		left = minf(left, slot.get_center().x)
		right = maxf(right, slot.get_center().x)
	var columns := 1 if pitch_x <= 0 else roundi((right - left) / pitch_x) + 1
	return {"columns": columns, "rows": band_centres.size(), "pitch": [roundi(pitch_x), roundi(pitch_y)]}


static func _whole_steps(step: float, pitch: float) -> bool:
	var times := roundf(step / pitch)
	return times >= 1 and absf(step - times * pitch) <= 0.2 * pitch


static func _middle(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	return float(sorted[sorted.size() / 2])


## The frames: each a list of cells (`{sheet, rect, slot}`) cut from the keyed
## sheets, placed so one pivot sits at one point of one frame size. align
## "bottom" puts the lowest row of art on one line and the art's centre of mass
## on one column (the feet, for a character); "center" puts the centre of mass
## at one point; "cell" keeps where the art sits in its cell, for a sheet whose
## cells are already aligned. Answers `{images: Array[Image], size: Vector2i,
## pivot: Vector2i}` or a failure.
static func frames(keyed: Array, picks: Array, align: String) -> Variant:
	var data: Array = []
	for image: Image in keyed:
		data.append(image.get_data())
	var pivots: Array = []
	# The art's reach from the pivot, each side; negative where every frame
	# leaves the same margin, which the frame size then leaves out.
	var left := -(1 << 30)
	var right := -(1 << 30)
	var up := -(1 << 30)
	var down := -(1 << 30)
	for pick: Array in picks:
		var box := Rect2i()
		var slot_box := Rect2i()
		var mass := 0.0
		var sum_x := 0.0
		var sum_y := 0.0
		for cell: Dictionary in pick:
			var rect: Rect2i = cell["rect"]
			var slot: Rect2i = cell["slot"]
			box = rect if box.size == Vector2i.ZERO else box.merge(rect)
			slot_box = slot if slot_box.size == Vector2i.ZERO else slot_box.merge(slot)
			var pixels: PackedByteArray = data[cell["sheet"]]
			var w: int = (keyed[cell["sheet"]] as Image).get_width()
			for y in range(rect.position.y, rect.end.y):
				for x in range(rect.position.x, rect.end.x):
					var a: int = pixels[(y * w + x) * 4 + 3]
					if a > 0:
						mass += a
						sum_x += a * (x + 0.5)
						sum_y += a * (y + 0.5)
		if mass <= 0.0:
			return FbUtil.error("empty_frame", "A frame has no art in it.")
		var pivot := Vector2i(floori(sum_x / mass), floori(sum_y / mass))
		match align:
			"bottom":
				pivot.y = box.end.y
			"cell":
				pivot = slot_box.position
		pivots.append(pivot)
		left = maxi(left, pivot.x - box.position.x)
		right = maxi(right, box.end.x - pivot.x)
		up = maxi(up, pivot.y - box.position.y)
		down = maxi(down, box.end.y - pivot.y)
	var size := Vector2i(left + right, up + down)
	var images: Array[Image] = []
	for f in picks.size():
		var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
		var pivot: Vector2i = pivots[f]
		for cell: Dictionary in picks[f]:
			var rect: Rect2i = cell["rect"]
			image.blit_rect(keyed[cell["sheet"]], rect, Vector2i(left, up) + rect.position - pivot)
		images.append(image)
	return {"images": images, "size": size, "pivot": Vector2i(left, up)}


## Every frame scaled to `height`, keeping its shape: by whole pixels
## (nearest) when the scale or its inverse is a whole number, so pixel art
## stays crisp, and Lanczos otherwise. `{images, size, how}`.
static func resized(images: Array[Image], size: Vector2i, height: int) -> Dictionary:
	var factor := float(height) / float(size.y)
	var width := maxi(1, roundi(size.x * factor))
	var whole := is_equal_approx(factor, roundf(factor)) or is_equal_approx(1.0 / factor, roundf(1.0 / factor))
	var how := Image.INTERPOLATE_NEAREST if whole else Image.INTERPOLATE_LANCZOS
	var out: Array[Image] = []
	for image in images:
		var copy := image.duplicate() as Image
		copy.resize(width, height, how)
		out.append(copy)
	return {"images": out, "size": Vector2i(width, height), "how": "nearest" if whole else "lanczos"}


## The frames laid out one animation to a row, frame by frame, each in a cell
## of the frame size: as an AtlasTexture region and as a Sprite2D's hframes
## and vframes both read it.
static func layout(rows: Array, size: Vector2i) -> Image:
	var columns := 1
	for row: Array in rows:
		columns = maxi(columns, row.size())
	var sheet := Image.create(columns * size.x, rows.size() * size.y, false, Image.FORMAT_RGBA8)
	for r in rows.size():
		var row: Array = rows[r]
		for c in row.size():
			sheet.blit_rect(row[c], Rect2i(Vector2i.ZERO, size), Vector2i(c * size.x, r * size.y))
	return sheet


## The picture of a sheet: as given, with each cell boxed and numbered from
## `first`, and with `keyed`, beside the keyed sheet on the matte with the same
## boxes. Scaled up by whole pixels when it is small.
static func sheet_panel(source: Image, keyed: Image, found: Array, first: int) -> Image:
	var w := source.get_width()
	var h := source.get_height()
	var scale := clampi(LOOK_EDGE / maxi(w, h), 1, LOOK_MOST_SCALE)
	var parts: Array[Image] = [_boxed(_on(source, SHEET_GROUND), found, first, scale)]
	if keyed != null:
		parts.append(_boxed(_on(keyed, MATTE), found, first, scale))
	return squarest(parts)


## The picture of the frames: one row per animation, on the matte, each frame
## numbered with the cells it came from and each row with its number.
static func frames_panel(rows: Array, labels: Array, size: Vector2i) -> Image:
	var columns := 1
	for row: Array in rows:
		columns = maxi(columns, row.size())
	var scale := clampi(LOOK_EDGE / maxi(columns * (size.x + GAP), rows.size() * (size.y + GAP)), 1, LOOK_MOST_SCALE)
	var fw := size.x * scale
	var fh := size.y * scale
	var digit := 3 if columns * fw >= 600 else 2
	var label_h := 7 * digit + 2
	var margin := 3 * (4 * digit) + 6
	var panel := Image.create(margin + columns * (fw + GAP) + GAP, rows.size() * (fh + label_h + GAP) + GAP, false, Image.FORMAT_RGBA8)
	panel.fill(SURROUND)
	for r in rows.size():
		var y := GAP + r * (fh + label_h + GAP)
		_number(panel, 2, y + label_h, str(r + 1), digit)
		var row: Array = rows[r]
		for c in row.size():
			var x := margin + GAP + c * (fw + GAP)
			var framed := _on(row[c], MATTE)
			framed.resize(fw, fh, Image.INTERPOLATE_NEAREST)
			panel.blit_rect(framed, Rect2i(0, 0, fw, fh), Vector2i(x, y + label_h))
			_number(panel, x, y, str(labels[r][c]), digit)
	return panel


## Panels side by side or one under another on the surround, whichever is
## nearer square: a picture much taller than wide reaches a model cut in
## parts, and one much wider is scaled down.
static func squarest(panels: Array[Image]) -> Image:
	var row := _row(panels)
	var column := _column(panels)
	var row_ratio := float(maxi(row.get_width(), row.get_height())) / float(maxi(1, mini(row.get_width(), row.get_height())))
	var column_ratio := float(maxi(column.get_width(), column.get_height())) / float(maxi(1, mini(column.get_width(), column.get_height())))
	return row if row_ratio < column_ratio else column


static func _on(image: Image, ground: Color) -> Image:
	var out := Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8)
	out.fill(ground)
	out.blend_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i.ZERO)
	return out


static func _boxed(image: Image, found: Array, first: int, scale: int) -> Image:
	image.resize(image.get_width() * scale, image.get_height() * scale, Image.INTERPOLATE_NEAREST)
	var line := 1 if scale < 3 else 2
	var digit := 2 if image.get_width() < 900 else 3
	for k in found.size():
		var cell: Dictionary = found[k]
		var rect: Rect2i = cell["rect"] if cell["pixels"] > 0 else cell["slot"]
		var r := Rect2i(rect.position * scale, rect.size * scale).grow(line)
		_outline(image, r, BOX, line)
		_number(image, r.position.x, r.position.y - 5 * digit - 2, str(first + k), digit)
	return image


static func _outline(image: Image, r: Rect2i, colour: Color, line: int) -> void:
	image.fill_rect(Rect2i(r.position.x, r.position.y, r.size.x, line), colour)
	image.fill_rect(Rect2i(r.position.x, r.end.y - line, r.size.x, line), colour)
	image.fill_rect(Rect2i(r.position.x, r.position.y, line, r.size.y), colour)
	image.fill_rect(Rect2i(r.end.x - line, r.position.y, line, r.size.y), colour)


## Draws `text` (digits and "+") in white on a black plate, its top left at
## x, y, kept inside the picture.
static func _number(image: Image, x: int, y: int, text: String, digit: int) -> void:
	var width := text.length() * 4 * digit + digit
	var height := 5 * digit + 2 * digit
	x = clampi(x, 0, maxi(0, image.get_width() - width))
	y = clampi(y, 0, maxi(0, image.get_height() - height))
	image.fill_rect(Rect2i(x, y, width, height), Color.BLACK)
	for t in text.length():
		var glyph: Array = GLYPHS.get(text[t], [])
		for row in glyph.size():
			for col in 3:
				if (int(glyph[row]) >> (2 - col)) & 1:
					image.fill_rect(Rect2i(x + digit + t * 4 * digit + col * digit, y + digit + row * digit, digit, digit), Color.WHITE)


static func _column(parts: Array[Image]) -> Image:
	var width := 0
	var height := GAP
	for part in parts:
		width = maxi(width, part.get_width())
		height += part.get_height() + GAP
	var out := Image.create(width + 2 * GAP, height, false, Image.FORMAT_RGBA8)
	out.fill(SURROUND)
	var y := GAP
	for part in parts:
		out.blit_rect(part, Rect2i(Vector2i.ZERO, part.get_size()), Vector2i(GAP, y))
		y += part.get_height() + GAP
	return out


static func _row(parts: Array[Image]) -> Image:
	var width := GAP
	var height := 0
	for part in parts:
		width += part.get_width() + GAP
		height = maxi(height, part.get_height())
	var out := Image.create(width, height + 2 * GAP, false, Image.FORMAT_RGBA8)
	out.fill(SURROUND)
	var x := GAP
	for part in parts:
		out.blit_rect(part, Rect2i(Vector2i.ZERO, part.get_size()), Vector2i(x, GAP))
		x += part.get_width() + GAP
	return out
