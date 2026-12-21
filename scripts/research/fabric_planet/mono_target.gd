extends Node3D
const Slab = preload("res://scripts/research/fabric_planet/mono_slab.gd")
const Surface = preload("res://scripts/research/fabric_planet/mono_surface.gd")
const Debris = preload("res://scripts/research/fabric_planet/mono_debris.gd")
const Brick = preload("res://scripts/research/fabric_planet/brick_wall.gd")
const COLORS := ["c05e40","9d988f","647786"]
var kind: int
var slab: Slab
var brick: Brick
var debris: Debris
var shell: StaticBody3D
var cracks: MeshInstance3D
var skin: Surface
var debug := false
var batch: MultiMesh
var shot := MeshInstance3D.new()
var aim := Vector2.ZERO
var speed := 0.0
var kg := 0.0
var shots := 0
var misses := 0
var missed := false
var build_us := 0


func setup(index: int) -> void:
	kind = index
	add_child(shot)
	var sphere := SphereMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("ffb43b")
	sphere.material = mat
	shot.mesh = sphere
	shot.visible = false
	if kind==0:
		brick = Brick.new()
		var mesh := MultiMeshInstance3D.new()
		batch = MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_colors = true
		batch.instance_count = Brick.COUNT
		var cube := BoxMesh.new()
		cube.size = Vector3(0.291,0.179,0.295)
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		cube.material = m
		batch.mesh = cube
		mesh.multimesh = batch
		mesh.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(mesh)
		_draw_bricks()
		_brick_shapes()
	else:
		slab = Slab.new(kind-1)
		debris = Debris.new()
		debris.color = Color(COLORS[kind]).darkened(0.24)
		debris.density = Slab.RHO[kind-1]
		add_child(debris)
		cracks = MeshInstance3D.new()
		add_child(cracks)
		_build()


static func _mesh(pts: PackedVector3Array,tint: Color) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if pts.is_empty():
		return mesh
	var normals := PackedVector3Array()
	normals.resize(pts.size())
	for i in range(0,pts.size(),3):
		var n := (pts[i+2]-pts[i]).cross(pts[i+1]-pts[i]).normalized()
		normals[i] = n
		normals[i+1] = n
		normals[i+2] = n
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pts
	arrays[Mesh.ARRAY_NORMAL] = normals
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 0.94
	mesh.surface_set_material(0,m)
	return mesh


func _build() -> void:
	var start := Time.get_ticks_usec()
	if shell!=null:
		shell.free()
	shell = StaticBody3D.new()
	add_child(shell)
	skin = Surface.new()
	if slab.depth.is_empty():
		skin.wall = slab
		var box := BoxShape3D.new()
		box.size = Vector3(6,3,Slab.D)
		var solid := CollisionShape3D.new()
		solid.shape = box
		solid.position = box.size*0.5
		shell.add_child(solid)
		var model := MeshInstance3D.new()
		var cube := BoxMesh.new()
		cube.size = box.size
		model.mesh = cube
		model.material_override = _finish()
		model.position = solid.position
		shell.add_child(model)
		overlay(debug)
		build_us = Time.get_ticks_usec()-start
		return
	var pts := skin.build(slab)
	if not pts.is_empty():
		var view := MeshInstance3D.new()
		view.mesh = _mesh(pts,Color(COLORS[kind]))
		view.material_override = _finish()
		shell.add_child(view)
		var col := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(pts)
		col.shape = shape
		shell.add_child(col)
	overlay(debug)
	build_us = Time.get_ticks_usec()-start


func overlay(on: bool) -> void:
	debug = on
	if slab!=null:
		cracks.mesh = _mesh(skin.lines(on),Color("ff972f" if on else "231b1b"))


func _brick_pos(i: int) -> Vector3:
	var at := brick.centers[i]
	if not brick.hp[i]:
		var pose: Vector4 = brick.rubble[i]
		at = Vector3(pose.x,pose.y,pose.z)
	return Vector3(3+at.x*1.25,at.y*3/2.08,0.15+at.z)


func _draw_bricks() -> void:
	for i in Brick.COUNT:
		var rotation := Basis.IDENTITY if brick.hp[i] else Basis(Vector3.BACK,brick.rubble[i].w)
		batch.set_instance_transform(i,Transform3D(rotation,_brick_pos(i)))
		batch.set_instance_color(i,Color(COLORS[0]).darkened(0.045*(i%5)+0.4*(1-brick.hp[i]/100.0)))


func _brick_shapes() -> void:
	if shell!=null:
		shell.free()
	shell = StaticBody3D.new()
	add_child(shell)
	for y in Brick.ROWS:
		var x := 0
		while x<Brick.COLS:
			if not brick.hp[y*Brick.COLS+x]:
				x += 1
				continue
			var first := x
			while x<Brick.COLS and brick.hp[y*Brick.COLS+x]:
				x += 1
			var shape := BoxShape3D.new()
			shape.size = Vector3((x-first)*0.3,3.0/16,Slab.D)
			var col := CollisionShape3D.new()
			col.shape = shape
			col.position = _brick_pos(y*Brick.COLS+first)+Vector3.RIGHT*(x-first-1)*0.15
			shell.add_child(col)


func busy() -> bool:
	return shot.visible or (brick.phase!=0 if brick else not debris.active.is_empty())


func fire(p: Vector2,mass: float,velocity: float) -> bool:
	if busy() or not p.is_finite() or Slab.cell(p)<0 or mass not in [3.0,24.0,84.0] or velocity<4 or velocity>36 or not is_finite(velocity):
		return false
	missed = false
	aim = p
	speed = velocity
	kg = mass
	shot.position = Vector3(p.x,p.y,3.8)
	shot.scale = Vector3.ONE*(0.13+sqrt(mass)*0.021)
	shot.visible = true
	shots += 1
	return true


func _contact() -> void:
	shot.visible = false
	if brick:
		var row := floori(aim.y*16/3)
		var col := floori(aim.x/0.3-(0.25 if row%2 else -0.25))
		var i := row*20+col
		if col<0 or col>=20 or not brick.hp[i]:
			missed = true
			misses += 1
			return
		# Preserve the original fracture law, remap the velocity to the
		# equivalent normal energy for the largest original projectile.
		brick.preset = 2 if kg>=24 else 0
		brick.velocity = Vector3.FORWARD*speed*sqrt(kg/Brick.MASS[brick.preset])
		brick._impact(i)
		brick.phase = Brick.BREAK
		_brick_shapes()
		_draw_bricks()
		return
	var prior := slab.compiles
	if not slab.strike(aim,0.5*kg*speed*speed):
		missed = true
		misses += 1
		return
	if prior==slab.compiles:
		overlay(debug)
		build_us = 0
		return
	_build()
	for group in slab.fallen:
		debris.launch(group,Transform3D(Basis.IDENTITY,Vector3.FORWARD*0.33),Vector3.FORWARD*1.6)
	for group in slab.chips:
		var b: AABB = group.front()
		var offset := b.get_center()-Vector3(aim.x,aim.y,0)
		var lateral := -1.0 if offset.x<0 else 1.0
		debris.launch(group,Transform3D(Basis.IDENTITY,Vector3.BACK*0.34),
			Vector3(lateral*2.5,1.1+offset.y,2.2))
	slab.fallen.clear()
	slab.chips.clear()


func step(dt: float) -> void:
	if shot.visible:
		shot.position.z -= speed*dt
		var z := slab.surface(Slab.cell(aim)) if slab else Slab.D
		if shot.position.z<=z:
			_contact()
	elif brick:
		var old := brick.bakes
		if brick.tick():
			_draw_bricks()
			if brick.bakes!=old:
				_brick_shapes()
	else:
		debris.tick()


func _finish() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = preload("res://scripts/research/fabric_planet/mono_finish.gdshader")
	m.set_shader_parameter("base",Color(COLORS[kind]))
	m.set_shader_parameter("stone",kind==2)
	return m
