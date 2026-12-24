extends RefCounted
## Isolated probe. This fixture only writes geometry and materials.
## No scripted break points or special cases in the mechanical solver.
const M = preload("res://scripts/research/surface_cave/lab_material_catalog.gd")
const START := Vector3(0, 0.25, 4.25)
const CENTER := Vector3i(128, 40, 128)


static func seed_field(field) -> void:
	for z in range(-7, 13):
		for x in range(-8, 9):
			for y in range(-10, 12):
				var solid := y <= 0 or y >= 9 or absi(x) >= 7 or z <= -6 or z >= 11
				var p := Vector3i(64 + x, 20 + y, 64 + z)
				field.values[field.index(p)] = -0.125 if solid else 0.375
	for z in range(-4, 5):
		for x in range(-5, 6):
			for y in range(10, 12):
				_put(field, Vector3i(x, y, z), M.ROCK)
	for x in range(6, 14):
		for side in [-1, 1]:
			_put(field, Vector3i(side * x, 10, 0), M.ROCK)
	for x in range(-1, 2):
		for z in range(-1, 2):
			for y in range(1, 10):
				_put(field, Vector3i(x, y, z), M.ROCK)
	for x in range(-10, -4):
		for z in range(5, 11):
			for y in range(1, 4):
				_put(field, Vector3i(x, y, z), M.SOIL)


static func _put(field, offset: Vector3i, id: String) -> void:
	var q := CENTER + offset
	field.changes[q] = -0.125
	field.placed[q] = id
