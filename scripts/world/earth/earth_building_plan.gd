extends "res://scripts/research/fabric_planet/house_plan.gd"
## Concrete bays share FABRIC's load solver, damage model and part IDs.
## Wall coordinates run left to right on the front and back, then along Z.
const WALL_DEPTH := 6.0
const THICKNESS := 0.30
const COURSE := 0.48
const HEAD := 5 * COURSE
const CAP := 0.32
const SLAB := 0.24
const LEVEL := HEAD + CAP + SLAB
const PLINTH := Color("505359")
const LIMESTONE := Color("d9caba")
const SLATE := Color("354956")
const COPPER := Color("b7643f")
const END_BEARING := 0.14
const SLAB_BEARING := 0.24
var _colors := PackedColorArray()
var _tower := false
var _width: float


func _init(style := 0) -> void:
	if style == 0:
		super(false)
		return

	_tower = style == 2
	_width = 7.2 if _tower else 8.0
	var levels := 5 if _tower else 2
	var deck := []
	for level in levels:
		var walls := []
		for face in 4:
			walls.append(_facade(level, face, deck))
		deck = _floor(level, walls, level == levels - 1)
	_crown(levels * LEVEL, deck)
	count = pose.size()


func color_for(i: int) -> Color:
	return _colors[i]


func _block(k: int, p: Vector3, dims: Vector3, bearings: Array, color: Color, face := -1) -> int:
	var mass := dims.x * dims.y * dims.z * (230.0 if k == DECK else 335.0)
	var id := _part(k, Transform3D(Basis.IDENTITY, p), dims, mass, 185000.0, bearings, face)
	_colors.append(color)
	return id


func _wall_block(face: int, k: int, along: float, y: float, length: float, height: float,
		depth: float, bearings: Array, color: Color) -> int:
	var normal := 1 if face % 2 == 0 else -1
	var across := ((WALL_DEPTH if face < 2 else _width) - THICKNESS) * 0.5 * normal
	if depth > THICKNESS:
		across += (depth - THICKNESS) * 0.5 * normal
	if face < 2:
		return _block(k, Vector3(along, y, across), Vector3(length, height, depth), bearings, color, face)
	return _block(k, Vector3(across, y, along), Vector3(depth, height, length), bearings, color, face)


# Alternate piers and openings. The centre bay on the street is the entrance.
func _widths(side: bool) -> Array:
	if side:
		return [0.64, 1.56, 1.0, 1.56, 0.64]
	var window := _width * 0.5 - 0.70 - 1.22 - 0.70
	return [0.70, window, 1.22, 1.40, 1.22, window, 0.70]


func _facade(level: int, face: int, deck: Array) -> Array:
	var widths := _widths(face >= 2)
	var start := -(_width if face < 2 else WALL_DEPTH - THICKNESS * 2) * 0.5
	var base := level * LEVEL
	var caps := []
	var centers := []
	var cursor := start
	for i in widths.size():
		var length: float = widths[i]
		var along := cursor + length * 0.5
		cursor += length
		centers.append(along)
		var opening := i % 2 == 1
		var door := face == 0 and i == 3 and level == 0
		var outer := i == 0 or i == widths.size() - 1
		var strip := i if face < 2 else (deck.size() - 1 if face == 2 else 0)
		var bearings := [] if level == 0 else [[deck[strip]]]
		var column := []
		for row in (0 if door else (2 if opening else 5)):
			var y := base + (row + 0.5) * COURSE
			var color := Color("bdc5c8") if _tower else LIMESTONE
			if level == 0 and row == 0:
				color = PLINTH
			elif _tower and outer:
				color = SLATE
			elif opening:
				color = Color("587584") if _tower else Color("bd8d70")
			color = color.darkened(0.012 * ((pose.size() * 7 + row) % 5))
			var depth := THICKNESS + (0.1 if outer and _tower else 0.0)
			var id := _wall_block(face, BRICK, along, y, length, COURSE, depth, bearings, color)
			column.append(id)
			bearings = [[id]]
		if not column.is_empty():
			columns[Vector2i(face + level * 4, i)] = column
		if opening:
			caps.append(-1)
			if not door:
				var sill := _wall_block(face, BEAM, along, base + 2 * COURSE + 0.05,
					length, 0.10, 0.50, bearings, SLATE if _tower else COPPER)
				if _tower and (face >= 2 or i == 3):
					var low := 2 * COURSE + 0.10
					_wall_block(face, BEAM, along, base + (low + HEAD) * 0.5,
						0.09, HEAD - low, 0.19, [[sill]], COPPER)
			continue
		# Leave a seat at either end of each lintel, over the top pier block.
		var left := END_BEARING if i > 0 else 0.0
		var right := END_BEARING if i < widths.size() - 1 else 0.0
		caps.append(_wall_block(face, BEAM, along + (left - right) * 0.5, base + HEAD + CAP * 0.5,
			length - left - right, CAP, THICKNESS, bearings, SLATE if _tower and outer else LIMESTONE))
	for i in range(1, widths.size(), 2):
		var supports := [seats[caps[i - 1]][0], seats[caps[i + 1]][0]]
		caps[i] = _wall_block(face, BEAM, centers[i], base + HEAD + CAP * 0.5,
			widths[i] + 2 * END_BEARING, CAP, THICKNESS, supports, COPPER if _tower else SLATE)
	return caps


# Precast strips span from front to back. The outer strips also bear on the
# returns, so a damaged corner doesn't pull down the whole side of the tower.
func _floor(level: int, walls: Array, roof: bool) -> Array:
	var strips := []
	var widths := _widths(false)
	var cursor := -_width * 0.5
	var y := (level + 1) * LEVEL - SLAB * 0.5
	for i in widths.size():
		var left := i == 0
		var right := i == widths.size() - 1
		var supports := [[walls[0][i]], [walls[1][i]]]
		if left or right:
			var side: Array = walls[3 if left else 2]
			supports[0].append(side.front())
			supports[1].append(side.back())
		var overhang := 0.32 if roof or not _tower else 0.10
		var x: float = cursor + widths[i] * 0.5
		var width: float = widths[i]
		cursor += width
		# Window and door strips also rest on the edge of each adjacent cap.
		# A single failed pier releases its strip, leaving the next bay standing.
		if i % 2 == 1:
			width += 2 * SLAB_BEARING
			for face in 2:
				supports[face].append_array([walls[face][i - 1], walls[face][i + 1]])
		elif left or right:
			width -= SLAB_BEARING
			x += SLAB_BEARING * (-0.5 if left else 0.5)
		else:
			width -= 2 * SLAB_BEARING
		if left or right:
			x += (-0.5 if left else 0.5) * overhang
			width += overhang
		var canopy := 0.58 if level == 0 and i in [2, 3, 4] else 0.0
		var depth := WALL_DEPTH + 2 * overhang + canopy
		var slab := _block(DECK, Vector3(x, y, canopy * 0.5), Vector3(width, SLAB, depth),
			supports, Color("e4e2d7") if _tower else Color("ead8b9"))
		strips.append(slab)
		if roof:
			top.append(slab)
		else:
			middle.append(slab)
	return strips


func _crown(height: float, deck: Array) -> void:
	var rise := 0.52 if _tower else 0.26
	for i in deck.size():
		var slab: int = deck[i]
		var p := pose[slab].origin
		for direction in [-1, 1]:
			var edge := Vector3(p.x, height + rise * 0.5, direction * WALL_DEPTH * 0.5)
			_block(ROOF, edge, Vector3(size[slab].x, rise, 0.22), [[slab]], SLATE)
		if i == 0 or i == deck.size() - 1:
			var x := signf(p.x) * _width * 0.5
			_block(ROOF, Vector3(x, height + rise * 0.5, 0),
				Vector3(0.22, rise, WALL_DEPTH - 0.22), [[slab]], SLATE)
	if _tower:
		# Rooftop ventilation housing with a copper cap.
		var unit := _block(ROOF, Vector3(0, height + 0.60, -0.60), Vector3(2.5, 1.20, 2.6),
			[[deck[2], deck[3], deck[4]]], Color("677580"))
		_block(ROOF, Vector3(0, height + 1.30, -0.60), Vector3(2.92, 0.20, 3.02), [[unit]], COPPER)
