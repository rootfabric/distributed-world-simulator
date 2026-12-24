extends StaticBody3D
## Server physics for the level test range. One surface shared by all sites.
## A surface-net face belongs to the tile of its lower lattice endpoint.
const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
const SIDE := Field.CHUNK / Field.TILE
const OFFSET := Field.FINE * 0.5
var _shapes := {}
var _flat: CollisionShape3D
var _stamps := {}
var _outer := {}
var _centers := {}
const SurfaceNet = preload("res://scripts/research/surface_cave/adaptive_mesh.gd")


func setup(merge_flat := false) -> void:
	for z in range(-4,4):
		for x in range(-4,4):
			var key := Vector2i(x,z)
			var shape := CollisionShape3D.new()
			add_child(shape)
			_shapes[key] = shape
			_build(key,[])
	if merge_flat:
		# A pile straddling the edge of two adjacent boxes can force a
		# small rigid body down the shared face. Use one uninterrupted top
		# until excavation needs the per-column collision meshes.
		var box := BoxShape3D.new()
		box.size = Vector3(8,1,8)*Field.CHUNK
		_flat = CollisionShape3D.new()
		_flat.shape = box
		_flat.position = Vector3(-OFFSET,-Field.CHUNK*.5,-OFFSET)
		add_child(_flat)
		_flat.disabled = true
		_sync_flat()


func _sync_flat() -> void:
	if _flat==null:
		return
	_flat.disabled = not _stamps.is_empty()
	# An excavation or the hill can replace a distant column. Keep one
	# uninterrupted top across each remaining run of uncut columns.
	for z in range(-4,4):
		var first: CollisionShape3D
		var start := -4
		for x in range(-4,4):
			var node: CollisionShape3D = _shapes[Vector2i(x,z)]
			if not _flat.disabled:
				node.disabled = true
			elif not node.shape is BoxShape3D:
				node.disabled = false
				first = null
			else:
				node.disabled = first!=null
				if first==null:
					first = node
					start = x
				if x==3 or not _shapes[Vector2i(x+1,z)].shape is BoxShape3D:
					var width := float(x-start+1)
					first.shape.size = Vector3(width,1,1)*Field.CHUNK
					first.position.x = (start+width*.5)*Field.CHUNK-OFFSET


func rebuild(updated: Dictionary, tiles: Dictionary) -> void:
	for key in updated:
		if _outer.has(key):
			if is_instance_valid(_outer[key]):
				_outer[key].free()
			_outer.erase(key)
			_centers.clear()
	var blocks := {}
	for key: Vector3i in updated:
		var block := Vector2i(floori(float(key.x)/SIDE),floori(float(key.z)/SIDE))
		if not _shapes.has(block):
			continue
		var data: Dictionary = updated[key]
		if data.is_empty():
			_stamps.erase(key)
		elif not data.has("hill") and _stamps.get(key) == data.cuts:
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
	_sync_flat()


func _build(block: Vector2i, edits: Array) -> void:
	var node: CollisionShape3D = _shapes[block]
	var origin := Vector3(block.x,0,block.y)*Field.CHUNK
	if edits.is_empty():
		var box := BoxShape3D.new()
		# Uncut terrain is solid below the surface. A thin plate lets heavy
		# slabs force a small fragment through its underside during collapse.
		# Any excavation in this column replaces the box with real cave faces.
		box.size = Vector3.ONE*Field.CHUNK
		node.position = origin + Vector3(Field.CHUNK*0.5-OFFSET,-Field.CHUNK*0.5,Field.CHUNK*0.5-OFFSET)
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


# Outside the level range, keep a small shell of actual Earth triangles
# around every free body. Shapes share coordinates and the editing lattice.
func focus_bodies(points: Array, soil) -> void:
	var centers := {}
	for point: Vector3 in points:
		if absf(point.x)>60 or absf(point.z)>60 or point.y < -128.0:
			centers[Field.tile_of(point)] = true
	if centers == _centers:
		return
	_centers = centers
	var needed := {}
	for c: Vector3i in centers:
		for x in range(-1,2):
			for y in range(-1,2):
				for z in range(-1,2):
					var key := c+Vector3i(x,y,z)
					var block := Vector2i(floori(float(key.x)/SIDE),floori(float(key.z)/SIDE))
					if not _shapes.has(block):
						needed[key] = true
	for key in _outer.keys():
		if not needed.has(key):
			if is_instance_valid(_outer[key]):
				_outer[key].free()
			_outer.erase(key)
	for key: Vector3i in needed:
		if _outer.has(key):
			continue
		var data: Dictionary = soil.tiles[key] if soil.tiles.has(key) else SurfaceNet.new().build(soil.field,key)
		_outer[key] = null
		if data.indices.is_empty():
			continue
		var faces := PackedVector3Array()
		for idx in data.indices:
			faces.append(data.vertices[idx])
		var mesh := ConcavePolygonShape3D.new()
		mesh.backface_collision = true
		mesh.set_faces(faces)
		var shape := CollisionShape3D.new()
		shape.shape = mesh
		shape.position = Vector3(key)*Field.TILE
		add_child(shape)
		_outer[key] = shape
	soil.field.clear_cache()
