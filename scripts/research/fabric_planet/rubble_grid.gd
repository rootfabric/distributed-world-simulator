extends RefCounted
## Immutable render and picking geometry in panel coordinates. The body
## centre may move when mass is removed, so it is never baked into a tile.
const Slab = preload("mono_slab.gd")
const Steel = preload("building_steel.gd")
const Target = preload("mono_target.gd")
const TILE := 16
const COLS := Slab.NX/TILE
const FACES := [0,2,6,0,6,4,1,5,7,1,7,3,0,4,5,0,5,1,2,3,7,2,7,6,0,1,3,0,3,2,4,6,7,4,7,5]
const FINISH := [preload("m8_finish.gdshader"),preload("building_stone.gdshader"),preload("building_steel.gdshader")]
static var materials := {}
static var pristine := {}
var tiles := {}
var transform: Transform3D
var built := 0
var reused := 0


class Patch:
	var mesh: ArrayMesh
	var picker := TriangleMesh.new()
	var bounds: AABB

	func _init(points: PackedVector3Array,finish: ShaderMaterial) -> void:
		if points.is_empty():
			return
		mesh = Target._mesh(points,Color.WHITE)
		mesh.surface_set_material(0,finish)
		picker.create_from_faces(points)
		bounds = mesh.get_aabb().grow(0.00001)


static func finish(s: Slab) -> ShaderMaterial:
	var id := 2 if s is Steel else s.kind
	if not materials.has(id):
		var mat := ShaderMaterial.new()
		mat.shader = FINISH[id]
		materials[id] = mat
	return materials[id]


static func boxes(parts: Array) -> PackedVector3Array:
	var points := PackedVector3Array()
	points.resize(36*parts.size())
	var n := 0
	for box: AABB in parts:
		var corners := PackedVector3Array()
		for k in 8:
			corners.append(box.position+box.size*Vector3(k&1,(k>>1)&1,k>>2))
		for k in FACES:
			points[n] = corners[k]
			n += 1
	return points


static func mask(ids: PackedInt32Array) -> int:
	var dirty := 0
	for id in ids:
		var x := id%Slab.NX
		var y := id/Slab.NX
		for j in range(maxi(0,y-1)/TILE,mini(Slab.NY-1,y+1)/TILE+1):
			for i in range(maxi(0,x-1)/TILE,mini(Slab.NX-1,x+1)/TILE+1):
				dirty |= 1<<(j*COLS+i)
	return dirty


func compile(panel,s: Slab,previous: Dictionary,dirty: int) -> void:
	transform = panel.frame
	transform.basis = transform.basis*Basis.from_scale(panel.scale)
	transform.origin -= panel.center
	var mat := finish(s)
	if not panel.needs_skin():
		var points := boxes(panel.spans)
		panel.remap_side(points)
		tiles[-1] = Patch.new(points,mat)
		built = 1
		return
	var skin := Target.Surface.new()
	var detail := PackedByteArray()
	var clip: Rect2i = panel.footprint()
	# Empty regions of a detached shard can occupy almost the entire
	# reference plate. Never tessellate or cache those empty regions.
	var affected := -1 if clip.get_area()<Slab.N/2 else mask(PackedInt32Array(s.depth.keys()))
	for k in COLS*(Slab.NY/TILE):
		var region := Rect2i(k%COLS*TILE,k/COLS*TILE,TILE,TILE).intersection(clip)
		if not region.has_area():
			continue
		if not (dirty & (1<<k)) and previous.has(k):
			tiles[k] = previous[k]
			reused += 1
			continue
		var clean := region.get_area()==TILE*TILE and not (affected & (1<<k))
		var key := Vector3i(k,s.kind+2*int(s is Steel),int(panel.side))
		if clean and pristine.has(key):
			tiles[k] = pristine[key]
			reused += 1
			continue
		if detail.is_empty():
			detail = skin.detail_map(s,clip)
		var pts := skin.build(s,region,detail)
		if s is Steel:
			s.warp(pts)
		panel.remap_side(pts)
		tiles[k] = Patch.new(pts,mat)
		built += 1
		if clean:
			pristine[key] = tiles[k]


func intersect_segment(start: Vector3,stop: Vector3) -> Dictionary:
	var inverse := transform.affine_inverse()
	var a := inverse*start
	var b := inverse*stop
	var hit := {}
	for patch: Patch in tiles.values():
		if patch.mesh==null or patch.bounds.intersects_segment(a,b)==null:
			continue
		var result := patch.picker.intersect_segment(a,b)
		if not result.is_empty():
			b = result.position
			hit = result
	if not hit.is_empty():
		hit.position = transform*b
	return hit


func attach(parent: Node3D) -> void:
	for patch: Patch in tiles.values():
		if patch.mesh==null:
			continue
		var view := MeshInstance3D.new()
		view.mesh = patch.mesh
		view.transform = transform
		parent.add_child(view)
