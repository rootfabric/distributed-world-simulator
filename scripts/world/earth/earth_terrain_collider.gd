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
var _patches := {}
var _profile := ""
var _center := Field.CENTER
var _radius := Field.SEA
var _step := 4.0 / Field.SEA
var _dirty := false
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
	# An edit may now intersect an otherwise untouched radial patch.
	if not _patches.is_empty():
		_dirty = true
	for key in updated:
		if _outer.has(key):
			if is_instance_valid(_outer[key]):
				_outer[key].free()
			_outer.erase(key)
			_dirty = true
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


# Undisturbed surface is single valued along a radius. Sample that same
# function on equiangular cube faces without evaluating empty 3D cells.
# Keys include the face. Local origins keep sub-metre accuracy at antipodes.
const PATCH_CELLS := 8


func _patch_key(up: Vector3) -> Vector3i:
	var i := up.abs().max_axis_index()
	return Vector3i(i if up[i] > 0 else i+3,
		floori(atan(up[(i+1)%3] / absf(up[i])) / _step),
		floori(atan(up[(i+2)%3] / absf(up[i])) / _step))


func _patch(key: Vector3i, map) -> CollisionShape3D:
	var i := key.x % 3
	var d := Vector3.ZERO
	d[i] = 1 if key.x < 3 else -1
	var origin := Vector3.ZERO
	var vertices := PackedVector3Array()
	var faces := PackedVector3Array()
	for y in PATCH_CELLS+1:
		d[(i+2)%3] = tan((key.z + float(y)/PATCH_CELLS) * _step)
		for x in PATCH_CELLS+1:
			d[(i+1)%3] = tan((key.y + float(x)/PATCH_CELLS) * _step)
			var up := d.normalized()
			var p: Vector3 = _center + up * (map.level(up) if _profile == "moon" else Field.SEA + map.surface(up))
			if x == 0 and y == 0:
				origin = p
			var b := vertices.size()
			vertices.append(p - origin)
			if x > 0 and y > 0:
				var a := b - PATCH_CELLS - 2
				for j in [a,a+1,b,a,b,b-1]:
					faces.append(vertices[j])
	return _shape(faces, origin)


func _shape(faces: PackedVector3Array, origin: Vector3) -> CollisionShape3D:
	var mesh := ConcavePolygonShape3D.new()
	mesh.backface_collision = true
	mesh.set_faces(faces)
	var shape := CollisionShape3D.new()
	shape.shape = mesh
	shape.position = origin
	add_child(shape)
	return shape


func _clean(p: Vector3, soil) -> bool:
	if absf(p.y) < 160. and maxf(absf(p.x),absf(p.z)) < 84.:
		return false
	# Use the full dual grid near edits, including the halo of adjacent
	# shapes. Compare directions so falling bodies above a shaft never cap it.
	var up := (p - _center).normalized()
	for tile: Vector3i in soil.field.cuts:
		var delta := (Vector3(tile)*Field.TILE - _center).normalized() - up
		if delta.length_squared() * _radius * _radius < 24.*24.:
			return false
	return true


# Points are Earth-fixed metres. The same entry accepts future NPC focuses.
func focus_bodies(points: Array, soil) -> void:
	var centers := {}
	for point: Vector3 in points:
		if absf(point.x)>60 or absf(point.z)>60 or point.y < -128.0:
			centers[Field.tile_of(point)] = true
	var lunar: bool = soil.field.lunar_chart != null
	var profile: String = "moon" if lunar else soil.map.relief.key
	if _profile != profile:
		_profile = profile
		_center = soil.map.center if lunar else Field.CENTER
		_radius = soil.map.datum if lunar else Field.SEA
		_step = 4.0 / _radius
		for shape in _patches.values():
			shape.free()
		_patches.clear()
		_dirty = true
	if not _dirty and centers == _centers:
		return
	_dirty = false
	_centers = centers
	var needed := {}
	var radial := {}
	for c: Vector3i in centers:
		var p := (Vector3(c)+Vector3.ONE*.5)*Field.TILE
		if _clean(p,soil):
			var at := _patch_key((p - _center).normalized())
			for x in range(-1,2):
				for y in range(-1,2):
					radial[at+Vector3i(0,x,y)] = true
			continue
		for x in range(-1,2):
			for y in range(-1,2):
				for z in range(-1,2):
					var key := c+Vector3i(x,y,z)
					var block := Vector2i(floori(float(key.x)/SIDE),floori(float(key.z)/SIDE))
					if not _shapes.has(block) or absf(p.y) > 160.:
						needed[key] = true
	for key in _patches.keys():
		if not radial.has(key):
			_patches[key].free()
			_patches.erase(key)
	for key in radial:
		if not _patches.has(key):
			_patches[key] = _patch(key,soil.map)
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
		_outer[key] = _shape(faces,Vector3(key)*Field.TILE)
	soil.field.clear_cache()
