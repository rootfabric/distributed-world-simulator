extends RefCounted
## RefCounted data only. A single worker owns the field until the result is published.
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Volume = preload("res://scripts/world/planetary/generation/planet_volume.gd")
const Caves = Volume.Caves
const SITES := [
	["earth", Vector3i(2,4486,5954)],
	["moon", Vector3i(3,2520,1826)],
	["test_satellite", Vector3i(1,9,350)],
	["test_planet", Vector3i(0,4035,11864)],
]
const SIDE := 2
var volume: Volume
var frame: Transform3D
var title := ""
var tiles := {}
var result := {}
var error := ""


func configure(index: int) -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var name: String = SITES[index][0]
	var body := Layers.create(profiles[name])
	if body == null:
		error = "Не удалось прочитать профиль"
		return
	volume = Volume.new(body)


func prepare(index: int, snapshot: Dictionary) -> void:
	if volume == null:
		return
	var body := volume.body
	var name: String = SITES[index][0]
	if not snapshot.is_empty() and not volume.restore(snapshot):
		error = "Сохранение не подходит к профилю"
		return
	var cave := Caves.preview(body, SITES[index][1], body.cave_level())
	if cave.is_empty():
		error = "Нет пещеры по заданному адресу"
		return
	frame = cave.body_from_local
	frame.origin = frame * cave.geometry.first_entrance
	if not volume.focus(frame.origin) or not volume.active.has(cave.id):
		error = "Вход вне активного объёма"
		return
	title = name + "   ·   " + Caves.Planner.Catalog.get_type(cave.geometry.type).title
	var mid := Volume.Samples.tile_of(frame.origin)
	for z in range(-SIDE, SIDE + 1):
		for y in range(-SIDE, SIDE + 1):
			for x in range(-SIDE, SIDE + 1):
				var key := mid + Vector3i(x, y, z)
				tiles[key] = volume.tile(key)
	assemble()


func excavate(local: Vector3) -> void:
	var change := volume.dig(frame * local)
	if change.is_empty():
		return
	for key in change.dirty:
		if tiles.has(key):
			tiles[key] = volume.tile(key)
	assemble()


func assemble() -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var colors := PackedColorArray()
	var inverse := frame.basis.transposed()
	for tile: Dictionary in tiles.values():
		var first := vertices.size()
		var offset: Vector3 = tile.origin - frame.origin
		for i in tile.vertices.size():
			vertices.append(inverse * (offset + tile.vertices[i]))
			normals.append(inverse * tile.normals[i])
			colors.append(tile.colors[i])
		for j in tile.indices:
			indices.append(first + j)
	result = {"vertices": vertices, "indices": indices, "normals": normals, "colors": colors}
