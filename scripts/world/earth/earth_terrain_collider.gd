extends StaticBody3D
## Server physics for the level test range. One surface shared by all sites.
## A surface-net face belongs to the tile of its lower lattice endpoint.
const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
const SIDE := Field.CHUNK / Field.TILE
const OFFSET := Field.FINE * 0.5
var _shapes := {}
var _stamps := {}


func setup() -> void:
	for z in range(-4,4):
		for x in range(-4,4):
			var key := Vector2i(x,z)
			var shape := CollisionShape3D.new()
			add_child(shape)
			_shapes[key] = shape
			_build(key,[])


func rebuild(updated: Dictionary, tiles: Dictionary) -> void:
	var blocks := {}
	for key: Vector3i in updated:
		var block := Vector2i(floori(float(key.x)/SIDE),floori(float(key.z)/SIDE))
		if not _shapes.has(block):
			continue
		var data: Dictionary = updated[key]
		if data.is_empty():
			_stamps.erase(key)
		elif _stamps.get(key) == data.cuts:
			continue
		else:
			# The field appends subsequent cuts to the same packed array.
			_stamps[key] = data.cuts.duplicate()
		blocks[block] = []
	if blocks.is_empty():
		return
	for key: Vector3i in tiles:
		var block := Vector2i(floori(float(key.x)/SIDE),floori(float(key.z)/SIDE))
		if blocks.has(block):
			blocks[block].append([key,tiles[key]])
	for block in blocks:
		_build(block,blocks[block])


func _build(block: Vector2i, edits: Array) -> void:
	var node: CollisionShape3D = _shapes[block]
	var origin := Vector3(block.x,0,block.y)*Field.CHUNK
	if edits.is_empty():
		var box := BoxShape3D.new()
		box.size = Vector3(Field.CHUNK,0.3,Field.CHUNK)
		node.position = origin + Vector3(Field.CHUNK*0.5-OFFSET,-0.15,Field.CHUNK*0.5-OFFSET)
		node.shape = box
		return
	var faces := PackedVector3Array()
	var replaced := {}
	for edit in edits:
		var key: Vector3i = edit[0]
		var data: Dictionary = edit[1]
		var offset := Vector3(key)*Field.TILE-origin
		for id in data.indices:
			faces.append(offset + data.vertices[id])
		# A deep tunnel alone must leave the surface above it solid.
		if key.y == -1:
			replaced[Vector2i(key.x,key.z)-block*SIDE] = true
	var dx := Vector3.RIGHT*Field.TILE
	var dz := Vector3.BACK*Field.TILE
	for z in SIDE:
		for x in SIDE:
			if replaced.has(Vector2i(x,z)):
				continue
			var corner := dx*x + dz*z - Vector3(OFFSET,0,OFFSET)
			faces.append_array(PackedVector3Array([corner,corner+dx,corner+dx+dz,
				corner,corner+dx+dz,corner+dz]))
	var mesh := ConcavePolygonShape3D.new()
	mesh.backface_collision = true
	mesh.set_faces(faces)
	node.position = origin
	node.shape = mesh
