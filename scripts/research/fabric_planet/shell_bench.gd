extends Node3D
const Surface = preload("shell_surface.gd")
const Patch = preload("sheet_patch.gd")
const Paint = preload("ev_skin.gd")
const Finish = preload("shell_finish.gdshader")
const SIDE := Surface.SIDE
const STEP := SIDE+1
const HUB := Vector3(0,0.61,0)
const TYRE := 0.425
const HALF := 0.175
var sheet := Surface.new()
var body := StaticBody3D.new()
var patches: Array[Patch] = []
var paint := ShaderMaterial.new()
var heads := []
var wheel := Node3D.new()
var free_parts := []
var contact := PackedFloat64Array()
var wheel_body := StaticBody3D.new()
var resting := {}
var blocked := false
var jam: bool:
	get:
		return blocked or not resting.is_empty()
var motor := true
var rpm := 0.0
var bakes := 0
var last_count := 0
var last_us := 0
var peak_us := 0
var spin_visits := 0


func _ready() -> void:
	add_child(body)
	paint.shader = Finish
	paint.set_shader_parameter("tint",Color("f26e23"))
	contact.resize(Surface.COUNT)
	for id in Surface.COUNT:
		var coord := Vector2i(id%Surface.COLS,id/Surface.COLS)
		patches.append(Patch.new(body,coord*SIDE,paint))
	_supports()
	add_child(wheel)
	wheel.position = HUB
	Paint.wheel(wheel,1.0)
	_flush()
	bakes = 0


func _supports() -> void:
	for bolt in sheet.bolts:
		var h := Node3D.new()
		h.position = bolt.at
		h.quaternion = Quaternion(Vector3.BACK,bolt.normal)
		body.add_child(h)
		Paint.cylinder(h,Surface.BOLT_R,0.013,0.006,"142838")
		var nut := Paint.cylinder(h,0.033,0.025,0.022,"9bf5ef")
		nut.mesh.radial_segments = 6
		Paint.box(h,Vector3(0,0,0.036),Vector3(0.039,0.009,0.003),"192d43")
		heads.append(h)
		# Steel standoff ends at the sampled mounting point.
		var p: Vector3 = bolt.at
		var reach := p.z+0.47
		Paint.box(body,Vector3(p.x,p.y,p.z-reach*0.5),Vector3(0.055,0.055,reach),"687e8b")
		Paint.box(body,Vector3(p.x,p.y/2,-0.47),Vector3(0.073,p.y,0.085),"364959")
		Paint.box(body,Vector3(p.x,0.035,-0.28),Vector3(0.15,0.07,0.95),"425b68")
	Paint.box(body,Vector3(0,0.16,-0.47),Vector3(2.4,0.11,0.095),"253747")
	Paint.box(body,Vector3(0,0.31,-0.47),Vector3(0.21,0.60,0.21),"364959")
	var axle := Node3D.new()
	body.add_child(axle)
	axle.position = HUB
	Paint.cylinder(axle,0.1,0.4,-0.34,"83929a")
	var collider := CollisionShape3D.new()
	collider.position = HUB
	collider.rotation.x = PI/2
	collider.shape = CylinderShape3D.new()
	collider.shape.radius = TYRE
	collider.shape.height = 2*HALF
	add_child(wheel_body)
	wheel_body.add_child(collider)


func _normal(i: int) -> Vector3:
	var grid := sheet.pos
	var x := i%Surface.W
	var y := i/Surface.W
	var a := grid[i+int(x<Surface.NX)]-grid[i-int(x>0)]
	var b := grid[i+Surface.W*int(y<Surface.NY)]-grid[i-Surface.W*int(y>0)]
	return a.cross(b).normalized()


func _rebuild(id: int) -> void:
	var patch := patches[id]
	var pts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var grid := sheet.pos
	for local in STEP*STEP:
		var x := patch.origin.x+local%STEP
		var y := patch.origin.y+local/STEP
		var i := x+y*Surface.W
		pts.append(grid[i])
		normals.append(_normal(i))
		var edge := 0.0
		for cy in range(maxi(0,y-1),mini(y+1,Surface.NY)):
			for cx in range(maxi(0,x-1),mini(x+1,Surface.NX)):
				if not sheet.live[cy*Surface.NX+cx]:
					edge = 1.0
		colors.append(Color(minf(sheet.work[i]/sheet.material.tear,1),sheet.plastic[i].length(),edge))
	for y in SIDE:
		for x in SIDE:
			var cell := patch.origin.x+x+(patch.origin.y+y)*Surface.NX
			if not sheet.live[cell]:
				continue
			var i := x+y*STEP
			indices.append_array(PackedInt32Array([i,i+STEP,i+1,i+1,i+STEP,i+STEP+1]))
	patch.publish(pts,normals,colors,indices)
	contact[id] = _overlap(patch)


# Clip to tread width, then measure the closest radial approach of each
# clipped triangle. Cache one result per patch until the next shape change.
func _clip(vertices: PackedVector3Array,side: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	if not vertices:
		return out
	var prev := vertices[-1]
	for p in vertices:
		if (p.z*side<=HALF)!=(prev.z*side<=HALF):
			out.append(prev.lerp(p,(side*HALF-prev.z)/(p.z-prev.z)))
		if p.z*side<=HALF:
			out.append(p)
		prev = p
	return out


func _overlap(patch: Patch) -> float:
	var half := Vector3(TYRE,TYRE,HALF)
	if not patch.bounds.intersects(AABB(HUB-half,2.0*half)):
		return 0.0
	var depth := 0.0
	var f := patch.faces
	for i in range(0,f.size(),3):
		var section := PackedVector3Array([f[i]-HUB,f[i+1]-HUB,f[i+2]-HUB])
		if section[0].z>HALF and section[1].z>HALF and section[2].z>HALF:
			continue
		section = _clip(_clip(section,1),-1)
		for j in section.size():
			var a := section[j]
			var b := section[j-1]
			a.z = 0
			b.z = 0
			var near := Geometry3D.get_closest_point_to_segment(Vector3.ZERO,a,b)
			depth = maxf(depth,TYRE-near.length())
	return depth


func _flush() -> void:
	last_count = sheet.dirty.size()
	for id in sheet.dirty:
		_rebuild(id)
	sheet.dirty.clear()
	blocked = false
	for depth in contact:
		if depth>0.001:
			blocked = true
			break
	for n in heads.size():
		heads[n].visible = sheet.attached(n)
	if last_count:
		bakes += 1


func _wheel_contact(other: Node,piece: RigidBody3D,touching: bool) -> void:
	if other!=wheel_body:
		return
	if touching:
		resting[piece] = true
	else:
		resting.erase(piece)
	set_physics_process(true)


func _drop(group: Dictionary,ray: Vector3,unclamped: bool) -> void:
	# One dynamic body per island. Small oriented boxes preserve the arch.
	var moments := Vector3.ZERO
	var blocks := {}
	for c in group.cells:
		var i := Surface.vertex(c)
		var p := sheet.pos
		moments += (p[i]+p[i+1]+p[i+Surface.W]+p[i+Surface.W+1])*0.25*sheet.kg[c]
		var id: int = (c%Surface.NX)/4+(c/Surface.NX)/4*(Surface.NX/4)
		if not blocks.has(id):
			blocks[id] = []
		blocks[id].append(c)
	var center: Vector3 = moments/group.mass
	var piece := RigidBody3D.new()
	piece.mass = group.mass
	piece.position = center
	piece.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	piece.center_of_mass = Vector3.ZERO
	piece.continuous_cd = true
	piece.max_contacts_reported = 24
	piece.contact_monitor = true
	piece.body_entered.connect(_wheel_contact.bind(piece,true))
	piece.body_exited.connect(_wheel_contact.bind(piece,false))
	piece.angular_damp = 1.8
	piece.linear_damp = 0.5
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var remap := {}
	for cells in blocks.values():
		var start := indices.size()
		for c in cells:
			var i := Surface.vertex(c)
			for k: int in [i,i+Surface.W,i+1,i+1,i+Surface.W,i+Surface.W+1]:
				if not remap.has(k):
					remap[k] = vertices.size()
					vertices.append(sheet.pos[k]-center)
					normals.append(_normal(k))
					colors.append(Color(minf(sheet.work[k]/sheet.material.tear,1),sheet.plastic[k].length(),0))
				indices.append(remap[k])
		var origin := vertices[indices[start]]
		var tangent := (vertices[indices[start+2]]-origin).normalized()
		var normal := tangent.cross(vertices[indices[start+1]]-origin).normalized()
		var axes := Basis(tangent,normal.cross(tangent),normal)
		if absf(axes.determinant())<0.99:
			axes = Basis.IDENTITY
		var inv := axes.transposed()
		var bounds := AABB(inv*origin,Vector3.ZERO)
		for k in range(start+1,indices.size()):
			bounds = bounds.expand(inv*vertices[indices[k]])
		var shape := CollisionShape3D.new()
		shape.shape = BoxShape3D.new()
		shape.shape.size = bounds.size.max(Vector3.ONE*0.012)
		shape.transform = Transform3D(axes,axes*bounds.get_center())
		piece.add_child(shape)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var skin := Paint.mesh(piece,mesh,Vector3.ZERO,"e27534")
	skin.material_override = paint
	add_child(piece)
	# The stand has spring-loaded plungers behind its four clamps.
	piece.linear_velocity = ray*0.24
	if unclamped:
		piece.linear_velocity += Vector3(0,0.32,1.65)
	free_parts.append(piece)


func pick(origin: Vector3,ray: Vector3,reach := INF) -> Dictionary:
	var local := to_local(origin)
	var dir := global_basis.inverse()*ray
	var best := reach+0.000001
	var result := {}
	for n in heads.size():
		if not sheet.attached(n):
			continue
		var bolt: Dictionary = sheet.bolts[n]
		var d: float = dir.dot(bolt.normal)
		if absf(d)<0.00001:
			continue
		var t: float = (bolt.at+bolt.normal*0.024-local).dot(bolt.normal)/d
		var p := local+t*dir
		if t>=0 and t<best and p.distance_to(bolt.at+bolt.normal*0.024)<=Surface.BOLT_R:
			best = t
			result = {"point":p,"world":to_global(p),"bolt":n}
	for patch in patches:
		if not patch.faces or patch.bounds.intersects_ray(local,dir)==null:
			continue
		var f := patch.faces
		for i in range(0,f.size(),3):
			var p = Geometry3D.ray_intersects_triangle(local,dir,f[i],f[i+1],f[i+2])
			if p==null:
				continue
			var d := local.distance_to(p)
			if d<best:
				best = d
				result = {"point":p,"world":to_global(p),"bolt":-1}
	return result


func impact(hit: Dictionary,ray: Vector3,joules: float,spread: float) -> bool:
	var start := Time.get_ticks_usec()
	var dir := global_basis.inverse()*ray
	if not sheet.strike(hit.point,dir,joules,spread<1,hit.bolt):
		return false
	_flush()
	for group in sheet.releases:
		_drop(group,dir,hit.bolt>=0)
	sheet.releases.clear()
	if sheet.mass<=0.000001:
		sheet.last = "Крыло отделилось"
	last_us = Time.get_ticks_usec()-start
	peak_us = maxi(last_us,peak_us)
	set_physics_process(true)
	return true


func _physics_process(dt: float) -> void:
	if sheet.spring:
		sheet.relax(dt)
		_flush()
	var target := 52.0 if motor and not jam else 0.0
	rpm = move_toward(rpm,target,dt*(260 if jam else 84))
	if rpm>0:
		wheel.rotate_z(-rpm*TAU/60.0*dt)
		spin_visits += 1
	if not sheet.spring and rpm==0:
		set_physics_process(false)


func toggle_motor() -> void:
	motor = not motor
	set_physics_process(true)
