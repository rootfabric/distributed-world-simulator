extends StaticBody3D
## Fixed rim, material coordinates in XY, permanent deflection along -Z.
const Spec = preload("crash_material.gd")
const NX := 56
const NY := 48
const P := 0.05
const Catalog = preload("sheet_catalog.gd")
const Patch = preload("sheet_patch.gd")
# Each row fits in one signed Godot integer for this fixed 56-cell panel.
const FULL := (1<<NX)-1
const BORDER := 1|(1<<(NX-1))
const SIDE := 8
const COLS := NX/SIDE
const ROWS := NY/SIDE
const STEP := SIDE+1
const VERTICES := STEP*STEP
const W := NX*P
const H := NY*P
const STRIDE := NX+1
const N := STRIDE*(NY+1)
const FINISH = preload("sheet_finish.gdshader")
var thickness: float
var settings: Dictionary
var response: String
var seed: int
var support: StaticBody3D
var fractures := PackedVector2Array()
var solid := PackedInt64Array()
static var influence: Array[PackedInt32Array] = []
var patches: Array[Patch] = []
var dirty := {}
var line_dirty := {}
var support_dirty := {}
var ink := StandardMaterial3D.new()
var supported := PackedFloat64Array()
var facing: StaticBody3D
var rebuilt := 0
var last_rebuilt := 0
var chipped := 0.0
var pending := false
var batching := false
var staged := {}
var project_on_flush := false
var profile: Spec
var steel: bool
var density: float
var work := PackedFloat64Array()
var depth := PackedFloat64Array()
var torn := PackedByteArray()
var paint := ShaderMaterial.new()
var hits := 0
var bakes := 0
var lost := 0
var peak := 0.0
var last := "Целый"


func _init(hard: Variant) -> void:
	var key: String = ("steel" if hard else "iron") if hard is bool else hard
	settings = Catalog.get_profile(key)
	steel = key=="steel"
	response = settings.response
	seed = int(settings.seed)
	thickness = settings.thickness_mm/1000.0
	profile = Spec.new(settings.name,settings.dent,settings.bend,settings.tear,0,0,settings.travel_mm/1000.0,settings.flex)
	density = settings.density
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color("e4fcff" if response=="glass" else "282728")
	work.resize(N)
	depth.resize(N)
	torn.resize(NX*NY)
	solid.resize(NY)
	solid.fill(FULL)
	paint.shader = preload("layers_glass.gdshader") if response=="glass" else FINISH
	paint.set_shader_parameter("tint",Color(settings.tint))
	paint.set_shader_parameter("kind",["metal","fiber","glass","stone"].find(response))
	if influence.is_empty():
		_build_influence()
	for y in ROWS:
		for x in COLS:
			dirty[patches.size()] = true
			patches.append(Patch.new(self,Vector2i(x,y)*SIDE,paint))
	_compile()
	bakes = 0
	rebuilt = 0
	last_rebuilt = 0


static func _build_influence() -> void:
	# Include the shared edge and the one-sample normal stencil.
	assert(NX<63 and NX%SIDE==0 and NY%SIDE==0)
	for y in NY+1:
		for x in NX+1:
			var ids := PackedInt32Array()
			for py in range(maxi(0,y-2)/SIDE,mini(NY-1,y+1)/SIDE+1):
				for px in range(maxi(0,x-2)/SIDE,mini(NX-1,x+1)/SIDE+1):
					ids.append(py*COLS+px)
			influence.append(ids)


func _mark(i: int) -> void:
	for id in influence[i]:
		dirty[id] = true


func _remove_cell(cell: int) -> void:
	torn[cell] = 1
	solid[cell/NX] &= ~(1<<(cell%NX))
	lost += 1
	var i := cell+cell/NX
	_mark(i)
	_mark(i+STRIDE+1)


func mass() -> float:
	return (NX*NY-lost)*P*P*thickness*density-chipped


func _supported() -> void:
	# Flood four-connected runs from the unbreakable border. A tear can
	# detach an island far beyond the impact footprint. Only detached
	# cells invalidate additional patches, never the rows traversed here.
	var reach := PackedInt64Array()
	reach.resize(NY)
	reach.fill(BORDER)
	reach[0] = FULL
	reach[NY-1] = FULL
	var changed := true
	var step := 1
	while changed:
		changed = false
		for k in range(1,NY-1):
			var y := k if step==1 else NY-1-k
			if reach[y]==solid[y]:
				continue
			var row := (reach[y-1]|reach[y]|reach[y+1])&solid[y]
			while row!=solid[y]:
				var more := ((row<<1)|(row>>1))&solid[y]
				if (more|row)==row:
					break
				row |= more
			if row!=reach[y]:
				changed = true
				reach[y] = row
		step = -step
	for y in NY:
		var detached := solid[y]&~reach[y]
		if detached:
			for x in NX:
				if detached&(1<<x):
					_remove_cell(y*NX+x)


func strike(at: Vector2,energy: float,compact: bool,delay_mesh := false) -> void:
	hits += 1
	last_rebuilt = 0
	var radius := 0.21 if compact else clampf(0.40+0.0028*sqrt(energy),0.40,0.68)
	var specific := energy/(PI*radius*radius*density*thickness)
	if specific<=profile.dent:
		last = "Упругий отклик"
		return
	var before := lost
	var brittle := response in ["glass","stone"]
	var paper := response=="fiber"
	var severity := 0.0
	# Stable variation by impact site and grade, independent of shot order.
	var phase := 4.0*sin(at.x*9+at.y*3+seed)
	var lobes := 5+seed%3+int(compact)
	var r := Vector2.ONE*radius
	var lo := Vector2i(((at-r)/P).floor()).max(Vector2i.ONE)
	var hi := Vector2i(((at+r)/P).ceil()).min(Vector2i(NX-1,NY-1))
	for y in range(lo.y,hi.y+1):
		for x in range(lo.x,hi.x+1):
			var delta := Vector2(x,y)*P-at
			if paper:
				delta *= Vector2(1.3,1.0)
			var angle := delta.angle()
			var petal := 0.5+0.5*cos(lobes*angle+phase+0.8*sin(3.0*angle))
			var d := delta.length()/radius
			if specific>profile.tear:
				d *= 1.0+(0.38 if compact else 0.19)*petal
			if d>=1.0:
				continue
			var i := y*STRIDE+x
			var weight := (1.0-d*d)**2
			if compact:
				weight *= weight
			var local := specific*weight-profile.dent
			if local<=0:
				continue
			work[i] += local
			_mark(i)
			severity = maxf(severity,work[i])
			if brittle:
				if response=="stone":
					depth[i] = minf(thickness,profile.crush*pow(work[i]/profile.tear,0.84))
				continue
			var yield_ratio := work[i]/(profile.bend-profile.dent)
			var bend := 0.104*profile.flex*pow(yield_ratio,0.58)
			var limit := profile.crush*(0.50 if compact else 1.0)
			# A folded lip near fracture. Radial variation keeps attached petals.
			var fold := smoothstep(0.50,1.2,work[i]/profile.tear)*petal*0.095
			if paper:
				fold *= 0.28+0.22*cos(x*PI)
			depth[i] = maxf(depth[i],minf(limit,bend)+fold)
	if severity==0:
		last = "Упругий отклик"
		return
	if brittle:
		_cracks(at,radius,specific)
	for y in range(lo.y,mini(NY-1,hi.y+1)):
		for x in range(lo.x,mini(NX-1,hi.x+1)):
			var id := y*NX+x
			if torn[id]:
				continue
			var i := y*STRIDE+x
			var strain := (work[i]+work[i+1]+work[i+STRIDE]+work[i+STRIDE+1])*0.25
			var delta := (Vector2(x,y)+Vector2.ONE*0.5)*P-at
			var strength := 1.0+0.32*cos(lobes*delta.angle()+phase)+0.08*sin(id*1.7)
			if paper:
				strength = 0.95+0.3*sin(x*3.1)+0.09*cos(y*1.9)
			elif brittle:
				strength = 1.0+0.23*sin(id*2.7)+0.14*cos(delta.angle()*9.0)
			if strain>profile.tear*strength:
				_remove_cell(id)
	if lost>before:
		_supported()
		last = "Пробоина" if brittle else "Разрыв"
	else:
		last = "Изгиб" if severity>=profile.bend-profile.dent else "Вмятина"
		if brittle:
			last = "Скол" if response=="stone" and severity>profile.bend else "Трещины"
		elif paper:
			last = "Смятие"
	pending = true
	if not delay_mesh:
		_compile()


func _compile() -> void:
	pending = false
	# A rear-only hit can affect a previously bent edge. Wait for the
	# next facing bake and invalidate only where its constraint changed.
	if facing:
		facing.support_dirty.merge(dirty)
	if support:
		if supported.is_empty():
			supported.resize(N)
		for id in support_dirty:
			if not dirty.has(id) and _support_changed(patches[id]):
				dirty[id] = true
		support_dirty.clear()
	if batching:
		# Work, tears and support advance in launch order. Only publication
		# of meshes, crack lines and collision shapes waits for end of tick.
		if support:
			project_on_flush = true
		else:
			for id in dirty:
				_measure(patches[id])
			_totals()
		staged.merge(dirty)
		dirty.clear()
	else:
		_publish(dirty,false)


func hold_facing() -> void:
	# A direct hit through a hole must not pull the steel after the stone.
	if project_on_flush:
		for id in staged:
			_project(patches[id])
		project_on_flush = false


func flush() -> void:
	batching = false
	if staged:
		_publish(staged,not project_on_flush)
		project_on_flush = false


func _publish(regions: Dictionary,projected: bool) -> void:
	last_rebuilt = regions.size()
	rebuilt += last_rebuilt
	for id in regions:
		var patch := patches[id]
		if support and not projected:
			_project(patch)
		_rebuild(patch)
		if patch.segments or patch.lines.mesh:
			line_dirty[id] = true
	for id in line_dirty:
		_draw_cracks(patches[id])
	regions.clear()
	line_dirty.clear()
	_totals()
	bakes += 1


func _totals() -> void:
	peak = 0.0
	chipped = 0.0
	for patch in patches:
		peak = maxf(peak,patch.peak)
		chipped += patch.chipped


# A shot can eject its own debris before the frame ends. Measure the
# changed cells without generating any temporary surfaces or colliders.
func _measure(patch: Patch) -> void:
	var high := 0.0
	var mass_loss := 0.0
	var stone := response=="stone"
	var scale := P*P*density*0.25
	if response!="glass":
		for y in SIDE:
			var base := (patch.origin.y+y)*NX+patch.origin.x
			var vertex := base+patch.origin.y+y
			for x in SIDE:
				if torn[base+x]:
					continue
				var j := vertex+x
				var a := depth[j]
				var b := depth[j+1]
				var c := depth[j+STRIDE]
				var d := depth[j+STRIDE+1]
				high = maxf(high,maxf(maxf(a,b),maxf(c,d)))
				if stone:
					mass_loss += scale*(a+b+c+d)
	patch.peak = high
	patch.chipped = mass_loss


func _support_changed(patch: Patch) -> bool:
	var x0 := patch.origin.x
	var y0 := patch.origin.y
	for y in range(maxi(0,y0-1),mini(NY,y0+SIDE+1)+1):
		for x in range(maxi(0,x0-1),mini(NX,x0+SIDE+1)+1):
			var i := x+y*STRIDE
			if depth[i]>0 and supported[i]!=_limited(i):
				return true
	return false


func _limited(i: int) -> float:
	if depth[i]>0 and not support.open_vertex(i):
		return minf(depth[i],support.depth[i])
	return depth[i]


func _project(patch: Patch) -> void:
	var x0 := patch.origin.x
	var y0 := patch.origin.y
	for y in range(maxi(0,y0-1),mini(NY,y0+SIDE+1)+1):
		for x in range(maxi(0,x0-1),mini(NX,x0+SIDE+1)+1):
			var i := x+y*STRIDE
			supported[i] = _limited(i)


# XY stores the edge offset, Z marks an exposed lip for shading.
func _edge(x: int,y: int) -> Vector3:
	if lost and x>0 and x<NX and y>0 and y<NY:
		var j := x+y*NX
		var a := torn[j-NX-1]
		var b := torn[j-NX]
		var c := torn[j-1]
		var d := torn[j]
		var degree := a+b+c+d
		if degree>0 and degree<4:
			var direction := 1.0 if degree==1 else -1.0
			var shift := Vector3(b+d-a-c,c+d-a-b,0)*P*0.22*direction
			shift.z = 1
			return shift
	return Vector3.ZERO


func _rebuild(patch: Patch) -> void:
	var x0 := patch.origin.x
	var y0 := patch.origin.y
	var surface := supported if support else depth
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	points.resize(VERTICES)
	normals.resize(VERTICES)
	colors.resize(VERTICES)
	for local in VERTICES:
		var x := x0+local%STEP
		var y := y0+local/STEP
		var i := y*STRIDE+x
		points[local] = Vector3(x*P,y*P,-surface[i])
		var edge := _edge(x,y) if lost else Vector3.ZERO
		if edge.z>0:
			points[local] += Vector3(edge.x,edge.y,0)
		var dx := surface[i+int(x<NX)]-surface[i-int(x>0)]
		var dy := surface[i+STRIDE*int(y<NY)]-surface[i-STRIDE*int(y>0)]
		normals[local] = Vector3(dx,dy,2*P).normalized()
		colors[local] = Color(minf(work[i]/profile.tear,1.0),surface[i],edge.z)
	patch.chipped = 0
	var indices := PackedInt32Array()
	for y in SIDE:
		for x in SIDE:
			var id := (y+y0)*NX+x+x0
			if torn[id]:
				continue
			if response=="stone":
				var j := id+id/NX
				patch.chipped += P*P*density*0.25*(surface[j]+surface[j+1]+surface[j+STRIDE]+surface[j+STRIDE+1])
			var i := y*STEP+x
			indices.append_array(PackedInt32Array([i,i+STEP,i+1,i+1,i+STEP,i+STEP+1]))
	patch.publish(points,normals,colors,indices)


func contact(origin: Vector3,ray: Vector3,reach: float) -> Vector3:
	if staged:
		return _live_contact(origin,ray,reach)
	var box := AABB(Vector3(0,0,-peak-0.0001),Vector3(W,H,peak+0.0002))
	var end := origin+ray*reach if is_finite(reach) else origin
	if is_finite(reach) and box.intersects_segment(origin,end)==null:
		return Vector3.INF
	if box.intersects_ray(origin,ray)==null:
		return Vector3.INF
	var nearest := Vector3.INF
	var best := (reach+0.000001)**2
	for patch in patches:
		if not patch.faces or patch.bounds.intersects_ray(origin,ray)==null:
			continue
		var faces := patch.faces
		for i in range(0,faces.size(),3):
			var p = Geometry3D.ray_intersects_triangle(origin,ray,faces[i],faces[i+1],faces[i+2])
			if p!=null and origin.distance_squared_to(p)<best:
				best = origin.distance_squared_to(p)
				nearest = p
	return nearest


func open_vertex(i: int) -> bool:
	var x := i%STRIDE
	var y := i/STRIDE
	if x==0 or y==0 or x==NX or y==NY:
		return false
	var j := x+y*NX
	return torn[j] and torn[j-1] and torn[j-NX] and torn[j-NX-1]


func _cracks(at: Vector2,radius: float,specific: float) -> void:
	# Stored short segments are clipped again when material is removed.
	var rays := 13 if response=="glass" else 8
	var reach := minf(1.3,radius*(0.8+sqrt(specific/profile.tear)))
	for k in rays:
		var angle := TAU*k/rays+sin(k*9.1+at.x)*0.14
		var dir := Vector2.from_angle(angle)
		var prev := at
		for j in range(1,1+int(reach*(0.76+0.23*sin(8.3*k))/0.032)):
			var q := at+dir*j*0.032+dir.orthogonal()*sin(k*5.7+j*2.4)*0.011
			if q.x<0 or q.x>=W or q.y<0 or q.y>=H:
				break
			var id := _segment_owner(prev)
			patches[id].segments.append(prev)
			patches[id].segments.append(q)
			line_dirty[id] = true
			fractures.append(prev)
			fractures.append(q)
			prev = q
	if fractures.size()>8192:
		var excess := fractures.size()-8192
		var counts := {}
		for i in range(0,excess,2):
			var id := _segment_owner(fractures[i])
			counts[id] = counts.get(id,0)+2
		for id in counts:
			patches[id].segments = patches[id].segments.slice(counts[id])
			line_dirty[id] = true
		fractures = fractures.slice(excess)


static func _segment_owner(at: Vector2) -> int:
	var cell := sample_cell(at)
	return cell.y/SIDE*COLS+cell.x/SIDE


static func sample_cell(point: Vector2) -> Vector2i:
	return Vector2i(point/P).clamp(Vector2i.ZERO,Vector2i(NX-1,NY-1))


func _draw_cracks(patch: Patch) -> void:
	var segments := patch.segments
	var vertices := PackedVector3Array()
	for i in range(0,segments.size(),2):
		var a := segments[i]
		var b := segments[i+1]
		var u := sample_cell(a)
		var v := sample_cell(b)
		if torn[u.x+u.y*NX] or torn[v.x+v.y*NX]:
			continue
		vertices.append(Vector3(a.x,a.y,0.002-depth[u.x+u.y*STRIDE]))
		vertices.append(Vector3(b.x,b.y,0.002-depth[v.x+v.y*STRIDE]))
	patch.publish_lines(vertices,ink)

# A later round in this tick must see the current surface, including
# freshly opened holes. Clip the ray to the depth range and inspect only
# crossed cells, padded by one for displaced tear edges.
func _vertex(x: int,y: int) -> Vector3:
	var i := y*STRIDE+x
	var z := depth[i]
	if support:
		z = _limited(i) if project_on_flush else supported[i]
	var edge := _edge(x,y)
	return Vector3(x*P+edge.x,y*P+edge.y,-z)


func _live_contact(origin: Vector3,ray: Vector3,reach: float) -> Vector3:
	var low := Vector2i.ZERO
	var high := Vector2i(NX-1,NY-1)
	if absf(ray.z)>0.0000001:
		var bound := profile.crush+0.096 if support else peak+0.0001
		var t0 := (0.0001-origin.z)/ray.z
		var t1 := (-bound-origin.z)/ray.z
		var enter := maxf(0.0,minf(t0,t1))
		var leave := minf(reach,maxf(t0,t1))
		if leave<enter:
			return Vector3.INF
		var a := origin+ray*enter
		var b := origin+ray*leave
		var u := sample_cell(Vector2(a.x,a.y))
		var v := sample_cell(Vector2(b.x,b.y))
		low = low.max(u.min(v)-Vector2i.ONE)
		high = high.min(u.max(v)+Vector2i.ONE)
	var best := (reach+0.000001)**2
	var nearest := Vector3.INF
	for y in range(low.y,high.y+1):
		for x in range(low.x,high.x+1):
			if torn[x+y*NX]:
				continue
			var a := _vertex(x,y)
			var b := _vertex(x,y+1)
			var c := _vertex(x+1,y)
			var d := _vertex(x+1,y+1)
			for p in [Geometry3D.ray_intersects_triangle(origin,ray,a,b,c),
					Geometry3D.ray_intersects_triangle(origin,ray,c,b,d)]:
				if p!=null and origin.distance_squared_to(p)<best:
					best = origin.distance_squared_to(p)
					nearest = p
	return nearest
