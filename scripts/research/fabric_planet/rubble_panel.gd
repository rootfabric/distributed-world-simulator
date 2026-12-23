extends RefCounted
## A detached piece owns intervals in the source plate's coordinates. Geometry
## remains packed between impacts. Reconstruct the material grid only on hit.
const Slab = preload("mono_slab.gd")
const Steel = preload("building_steel.gd")
const Target = preload("mono_target.gd")
const Cut = preload("building_cut.gd")
var source: Slab
var spans: Array
var frame := Transform3D.IDENTITY
var scale := Vector3.ONE
var side := false
var center := Vector3.ZERO
var mesh: ArrayMesh
const Grid = preload("rubble_grid.gd")
var trace: Grid
var inherited := {}
var dirty := -1
var collision_rows := {}
var lines: ArrayMesh
var shapes := []
var compound: ConcavePolygonShape3D
# Share only immutable shape resources, never nodes or owner transforms.
static var box_cache := {}


func _init(slab: Slab,boxes: Array) -> void:
	source = slab
	spans = boxes


# Use the same lattice and layer count for horizontal and transverse plates.
# Align the jambs and sill exactly, even though their dimensions are not
# integer multiples of the facade pitch.
static func blank(id: String,parts: Array):
	var slab := Steel.new() if id=="steel" else Slab.new(int(id=="stone"))
	var p = new(slab,[])
	var box := Cut.bounds(parts)
	if box.size.y<box.size.x:
		p.frame = Transform3D(Basis(Vector3.RIGHT,Vector3.FORWARD,Vector3.UP),
			Vector3(box.position.x,box.position.y,box.end.z))
		p.scale = Vector3(box.size.x/6,box.size.z/3,box.size.y/Slab.D)
		p.spans = slab.boxes
	else:
		p.side = true
		p.frame = Transform3D(Basis(Vector3.BACK,Vector3.UP,Vector3.LEFT),Vector3(0.08,0,-2.39))
		p.scale.z = 0.16/Slab.D
		var holes: Array[Rect2i] = [Rect2i(22,10 if parts.size()==4 else 0,20,14 if parts.size()==4 else 24)]
		slab.openings(holes)
		p.spans = slab.boxes
	return p


func _map(v: Vector3,inverse: bool) -> Vector3:
	if not side:
		return v/scale if inverse else v*scale
	var p := v
	for axis in 2:
		var grid := Vector4(0,22,42,64)*Slab.P if axis==0 else Vector4(0,10,24,32)*Slab.P
		var real := Vector4(0,1.66,3.12,4.78) if axis==0 else Vector4(0,0.94,2.2,2.97)
		var a := real if inverse else grid
		var b := grid if inverse else real
		var j := 0 if v[axis]<a[1] else (1 if v[axis]<a[2] else 2)
		p[axis] = remap(v[axis],a[j],a[j+1],b[j],b[j+1])
	p.z = v.z/scale.z if inverse else v.z*scale.z
	return p


func local(p: Vector3) -> Vector3:
	return frame*_map(p,false)-center


func box_at(span: AABB) -> AABB:
	if frame==Transform3D.IDENTITY and scale==Vector3.ONE:
		return AABB(span.position-center,span.size)
	var a := local(span.position)
	var b := local(span.end)
	return AABB(a.min(b),(b-a).abs())


func parts() -> Array:
	var result := []
	for span in spans:
		result.append(box_at(span))
	return result


func child(slab: Slab,boxes: Array):
	var p = get_script().new(slab,boxes)
	p.frame = frame
	p.scale = scale
	p.side = side
	p.center = center
	return p


# Siblings can share an immutable history. Material outside the selected
# intervals must not reappear or contribute plastic work to a new hit.
func footprint() -> Rect2i:
	var bounds := Cut.bounds(spans)
	return Rect2i(roundi(bounds.position.x/Slab.P),roundi(bounds.position.y/Slab.P),
		roundi(bounds.size.x/Slab.P),roundi(bounds.size.y/Slab.P))


func materialize(surface_only := false) -> Slab:
	var metal := source is Steel
	var s := Steel.new() if metal else Slab.new(source.kind)
	s.free_panel = true
	s.bonds = source.bonds.duplicate()
	s.broken = source.broken
	s.voids = source.voids
	if is_same(spans,source.boxes):
		# The main connected component already has an exact sparse map.
		# Copy only mutable data, since separated siblings share the source.
		s.depth = source.depth.duplicate()
		s.packed_rows = source.packed_rows.duplicate()
		s.rear = source.rear.duplicate()
		s.strain = source.strain.duplicate()
		s.holes = source.holes
		if metal:
			s.offset = source.offset.duplicate()
			s.peak = source.peak
		s.mass = source.mass
		s.material_kg = s.mass
		s.moment = source.moment
		s.center = source.center
		s.boxes = source.boxes
		return s
	s.mass = 0.0
	s.moment = Vector3.ZERO
	s.boxes.clear()
	var empty := PackedByteArray()
	empty.resize(Slab.N)
	empty.fill(1)
	for box: AABB in spans:
		s.boxes.append(box)
		var kg := box.get_volume()*s.density
		s.mass += kg
		s.moment += kg*box.get_center()
		var back := roundi(box.position.z/Slab.DZ)
		var depth := Slab.L-roundi(box.end.z/Slab.DZ)
		for y in range(roundi(box.position.y/Slab.P),roundi(box.end.y/Slab.P)):
			for x in range(roundi(box.position.x/Slab.P),roundi(box.end.x/Slab.P)):
				var i := y*Slab.NX+x
				empty[i] = 0
				if back:
					s.rear[i] = back
				if depth or back:
					s.depth[i] = depth
				if metal and source.offset.has(i):
					s.offset[i] = source.offset[i]
					s.depth[i] = 0
				if source.strain.has(i):
					s.strain[i] = source.strain[i]
				elif source.detached_strain.has(i):
					s.strain[i] = source.detached_strain[i]
	var region := Rect2i(0,0,Slab.NX,Slab.NY)
	if surface_only:
		# Only neighbouring columns can contribute to a boundary vertex.
		# Never use this cropped view for fracture or connectivity.
		var clip := footprint()
		region = region.intersection(clip.grow(1))
		for key in s.bonds.keys():
			var k: int = key>>1
			# The apron provides samples for vertices on the perimeter.
			# Keep both endpoints inside the closed vertex bounds.
			var x := k%(Slab.NX+1)
			var y := k/(Slab.NX+1)
			var dy: int = key&1
			if x<clip.position.x or y<clip.position.y or x+1-dy>clip.end.x or y+dy>clip.end.y:
				s.bonds.erase(key)
	for y in range(region.position.y,region.end.y):
		for i in range(y*Slab.NX+region.position.x,y*Slab.NX+region.end.x):
			if empty[i]:
				s.depth[i] = Slab.L
	s.material_kg = s.mass
	s.center = s.moment/s.mass
	return s


func strike(at: Vector3,energy: float,direction := Vector3.ZERO) -> Dictionary:
	var p := _map(frame.affine_inverse()*(at+center),true)
	var uv := Vector2(p.x,p.y)
	# Hits on the rim may be just inside a missing neighbour. A contact
	# manifold can also report its centroid in a window.
	var best := INF
	var target := uv
	for box: AABB in spans:
		var q := uv.clamp(Vector2(box.position.x,box.position.y)+Vector2.ONE*0.00001,
			Vector2(box.end.x,box.end.y)-Vector2.ONE*0.00001)
		if uv.distance_squared_to(q)<best:
			best = uv.distance_squared_to(q)
			target = q
	var s := materialize()
	if s is Steel:
		s.dent_sign = -1.0 if direction.dot(frame.basis.z)>0 else 1.0
	var before := s.mass
	if not s.strike(target,energy):
		return {}
	var result := []
	if not s.boxes.is_empty():
		var main = child(s,s.boxes)
		if trace!=null:
			main.inherited = trace.tiles
			main.dirty = Grid.mask(s.changed)
			if footprint()==main.footprint():
				main.collision_rows = collision_rows.duplicate()
				for id in s.changed:
					main.collision_rows.erase(id/Slab.NX)
		result.append(main)
	for group in s.fallen:
		result.append(child(s,group))
	var action := "Раскол обломка" if s.mass<before else "Трещина"
	if s is Steel:
		action = "Разрыв стали" if s.mass<before else ("Изгиб стали" if s.changed.size() else "Удар")
	return {"panels":result,"action":action,"slab":s,"lost":s.mass<before}


func snapshot(chip := false):
	# The attached wall may be struck again before this job is launched.
	# Ejecta carry their actual thickness, not the intact column behind it.
	if chip:
		var parent := source
		source = Steel.new() if parent is Steel else Slab.new(parent.kind)
		source.bonds = parent.bonds.duplicate()
		source.broken = parent.broken
		source.strain = parent.detached_strain.duplicate()
	else:
		source = materialize()
	return self


func needs_skin() -> bool:
	if not source is Steel and Cut.bounds(spans).get_volume()<0.03:
		return false
	for box: AABB in spans:
		if box.position.z>0.00001:
			return false
	return (source is Steel and not source.offset.is_empty()) or not source.bonds.is_empty()


func remap_side(points: PackedVector3Array) -> void:
	if side:
		for i in points.size():
			var mapped := _map(points[i],false)
			points[i] = Vector3(mapped.x,mapped.y,points[i].z)


func compile_piece(_parts: Array,centroid: Vector3,tint: Color,_torn: bool):
	center += centroid
	var s := source if is_same(spans,source.boxes) or not needs_skin() else materialize(true)
	trace = Grid.new()
	trace.compile(self,s,inherited,dirty)
	inherited = {}
	for tile: Grid.Patch in trace.tiles.values():
		if tile.mesh!=null:
			mesh = tile.mesh
			break
	if not needs_skin():
		shapes = parts()
		return self
	if not s.bonds.is_empty():
		var skin := Target.Surface.new()
		skin.wall = s
		var marks := skin.lines(false)
		remap_side(marks)
		lines = Target._mesh(marks,Color("352f2b"))
	# Collision uses merged solid runs. Never bridge a hole. Quantise
	# plastic displacement only in the solver, not for picking or rendering.
	var ranges := {}
	for i in s.depth:
		if collision_rows.has(i/Slab.NX):
			continue
		if s.depth[i]==Slab.L:
			ranges[i] = 0
		elif s is Steel:
			# The signed high bits encode a bin, including reverse dents.
			ranges[i] = Slab.L+16*roundi(s.offset.get(i,0.0)/0.075)
		else:
			ranges[i] = 6 if s.depth[i]<=6 else 1
	for box in Slab.pack(ranges,true,footprint(),collision_rows):
		if s is Steel:
			box.position.z = -roundi(box.position.z/Slab.DZ)*0.075
			box.size.z = Slab.D
		shapes.append(box_at(box))
	return self


func attach(body: PhysicsBody3D) -> void:
	trace.attach(body)
	if lines!=null:
		var visible := MeshInstance3D.new()
		visible.mesh = lines
		visible.transform = trace.transform
		body.add_child(visible)
	for box: AABB in shapes:
		var col := CollisionShape3D.new()
		if not box_cache.has(box.size):
			var shape := BoxShape3D.new()
			shape.size = box.size*0.985
			if box_cache.size()>=256:
				box_cache.clear()
			box_cache[box.size] = shape
		col.shape = box_cache[box.size]
		col.position = box.get_center()
		body.add_child(col)


func static_shape() -> ConcavePolygonShape3D:
	if compound==null:
		var runs := []
		for box: AABB in shapes:
			var size := box.size*0.985
			runs.append(AABB(box.get_center()-size/2,size))
		compound = ConcavePolygonShape3D.new()
		compound.backface_collision = true
		compound.set_faces(Grid.boxes(runs))
	return compound
