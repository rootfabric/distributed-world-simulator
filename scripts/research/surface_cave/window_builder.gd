extends RefCounted
## Prepare plain mesh data. No scene tree, rendering or physics calls.
const Field = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
const Adaptive = preload("res://scripts/research/surface_cave/lab_adaptive_mesh.gd")
const Transition = preload("res://scripts/research/surface_cave/surface_transition.gd")
const COLUMNS := Field.CELLS.x / Field.TILE
const LAYERS := Field.CELLS.y / Field.PIECE
var field: Field
var window: Vector2i
var focus: Vector2i
var resident: Dictionary
var patches := {}
var blocks := {}
var horizon: Transition.Surface


func _init(source: Field, target: Vector2i, near: Vector2i, existing: Dictionary) -> void:
	field = source
	window = target
	focus = near
	resident = existing.duplicate()


func prepare(previous: Vector2i, initial := false) -> void:
	var moved := initial or window != previous
	field.set_center(Vector3(window.x, 0, window.y) * Field.TILE * Field.STEP)
	var transition := Transition.new(field)
	var active := Rect2i(focus + Vector2i(3, 3), Vector2i(2, 2))
	var volumes := {}
	for key in field.detailed:
		volumes[Vector2i(key.x, key.z)] = true
	for z in range(window.y, window.y + COLUMNS):
		for x in range(window.x, window.x + COLUMNS):
			var column := Vector2i(x, z)
			var cave := field.volume_column(column)
			var want := cave or active.has_point(column) or volumes.has(column)
			if resident.has(column):
				var rim := _rim(column - window) or _rim(column - previous)
				if resident[column] == want and not (moved and want and rim and (cave or volumes.has(column))):
					continue
			if want:
				blocks[column] = build_column(field, column)
			else:
				patches[column] = transition.patch(column)
	if moved:
		horizon = transition.horizon()


func _rim(p: Vector2i) -> bool:
	return p.x == 0 or p.y == 0 or p.x == COLUMNS - 1 or p.y == COLUMNS - 1


static func build_column(source: Field, column: Vector2i) -> Dictionary:
	var result := {}
	var start := column * Field.PER_TILE
	for z in range(start.y, start.y + Field.PER_TILE):
		for x in range(start.x, start.x + Field.PER_TILE):
			for y in LAYERS:
				var key := Vector3i(x, y, z)
				var piece := build_block(source, key)
				if not piece.indices.is_empty():
					result[key] = piece
	return result


static func build_block(field: Field, key: Vector3i) -> Adaptive:
	var mesh := Adaptive.new(field)
	var start := key * Field.PIECE
	var row := Field.PIECE + 1
	var plane := row * row
	var signs := PackedByteArray()
	signs.resize(plane * row)
	for z in row:
		for x in row:
			for y in row:
				signs[x + y * row + z * plane] = int(field.value(start + Vector3i(x, y, z)) < 0)
	var offsets := [1, row, row + 1, plane, plane + 1, plane + row, plane + row + 1]
	for z in Field.PIECE:
		for y in Field.PIECE:
			for x in Field.PIECE:
				var p := start + Vector3i(x, y, z)
				if field.cells.has(p):
					mesh.cube(p, true)
					continue
				var base := x + row * y + plane * z
				for offset in offsets:
					if signs[base + offset] != signs[base]:
						mesh.cube(p, false)
						break
	mesh.release_scratch()
	return mesh
