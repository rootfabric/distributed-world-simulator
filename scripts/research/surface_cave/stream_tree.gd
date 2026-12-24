extends Node3D
const Grid = preload("res://scripts/research/surface_cave/stream_grid.gd")
const Detail = preload("res://scripts/research/surface_cave/stream_detail.gd")
const Stone = preload("res://scripts/research/surface_cave/rock_body.gd")
const TERRAIN_SHADER = preload("res://scripts/research/surface_cave/stream.gdshader")
const WORKERS := 3
const CACHE := 96
const DURATION := .36
var slots := []
var tiles := {}
var want := {}
var splits := {}
var roots := []
var pending := []
var states := {}
var stone := ShaderMaterial.new()
var stone_mesh: ArrayMesh
var frame := Transform3D.IDENTITY
var focus := Vector3.UP
var altitude := 0.0
var last_plan := -1
var ready_world := false
var published := 0
var evicted := 0
var stale := 0
var triangles := 0
var depth := 0
var detailed := 0
var transitions := 0
var active := 0
var contacts := 0
var max_upload_us := 0
var last_upload_us := 0
var max_collider_us := 0
var last_collider_us := 0
var collider_count := 0
var failed := false
var max_blend_step := 0.0
var coverage := 0.0
var shown := 0
var morphing := 0


var natural := true
var drainage := false
var number := -1


func start(rocks := true, erosion := false, seed_value := -1) -> bool:
	natural = rocks
	drainage = erosion
	number = seed_value
	for i in WORKERS:
		var grid := Grid.new()
		if not grid.setup(natural,drainage,number):
			return false
		slots.append({"grid":grid,"id":-1,"result":{},"key":Vector4i.ZERO})
	for i in 6:
		roots.append(Vector4i(i,0,0,0))
	stone.shader = preload("res://scripts/research/surface_cave/stone.gdshader")
	stone.set_shader_parameter("landscape",true)
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	Stone._weathered(tool,Vector3.ONE,Stone.M.TYPES[Stone.M.ROCK].tint,3177)
	tool.generate_normals()
	stone_mesh = tool.commit()
	return true


func rebase(next: Transform3D) -> void:
	var inverse := next.affine_inverse()
	var change := inverse*frame
	frame = next
	for t in tiles.values():
		t.node.transform = inverse*Transform3D(Basis.IDENTITY,t.origin)
		for b in t.bodies:
			b.transform = change*b.transform
			b.linear_velocity = change.basis*b.linear_velocity
			b.angular_velocity = change.basis*b.angular_velocity
			b.reset_physics_interpolation()
	last_plan = -1


func _plan(k: Vector4i, now: int) -> void:
	var side := Grid.span(k.y)
	var distance := (Grid.direction(k,.5,.5)-focus).length()*Grid.R
	var available := tiles.has(k)
	want[k] = true
	if not available:
		# Prefer the descent corridor over refinements near the horizon.
		pending.append([k,k.y+distance/side*.78])
		return
	var t: Dictionary = tiles[k]
	t.used = now
	if k.y==Grid.DETAIL:
		return
	var bias := 1.22 if t.split else 1.0
	var range_factor := 2.25 if k.y<4 else 1.52
	if k.y==15: range_factor = 2.08
	if k.y==16: range_factor = 2.35
	var radius := range_factor*side
	var ceiling := side*(6.5 if k.y<4 else 3.5)
	if drainage and k.y>=12 and k.y<=14:
		# Resolve tributaries when surveying the hills from several km up.
		radius = maxf(radius,minf(altitude*.92,side*4.65))
		ceiling = side*9.0
	if k.y==Grid.LAST:
		ceiling = 410
		radius = 158
		if t.wet==Grid.W*Grid.W:
			return
	if k.y<2 or (distance<radius*bias and altitude<ceiling*bias):
		splits[k] = true
		for child in t.kids:
			_plan(child,now)


func _refresh(now: int) -> void:
	want.clear()
	splits.clear()
	pending.clear()
	for k in roots:
		_plan(k,now)
	pending.sort_custom(func(a,b):return a[1]<b[1])
	var cold := []
	for k in tiles:
		var t: Dictionary = tiles[k]
		if not want.has(k) and not t.node.visible and not t.split:
			cold.append([k,t.used])
	if cold.size()>CACHE:
		cold.sort_custom(func(a,b):return a[1]<b[1])
		for i in mini(6,cold.size()-CACHE):
			var k: Vector4i = cold[i][0]
			tiles[k].node.queue_free()
			tiles.erase(k)
			evicted += 1
			if k.y==Grid.DETAIL: break
	last_plan = now


static func _work(slot: Dictionary, key: Vector4i, parent: Dictionary) -> void:
	if key.y==Grid.DETAIL:
		slot.result = Detail.new().build(slot.grid,key,parent)
	else:
		slot.result = slot.grid.build(key,parent)


func _launch() -> void:
	for s in slots:
		if s.id!=-1:
			continue
		while pending.size()>0:
			var k: Vector4i = pending.pop_front()[0]
			if tiles.has(k) or slots.any(func(w):return w.id!=-1 and w.key==k):
				continue
			var source := {}
			if k.y>0:
				var shift := 0 if k.y==Grid.DETAIL else 1
				var key := Vector4i(k.x,k.y-1,k.z>>shift,k.w>>shift)
				if not tiles.has(key):
					continue
				# Copy only immutable array references. Never touch scene nodes from the job.
				var p: Dictionary = tiles[key]
				source = {"origin":p.origin,"points":p.points,"raw":p.raw,"potential":p.potential,"mesh":p.mesh}
			s.key = k
			s.id = WorkerThreadPool.add_task(_work.bind(s,k,source),false,"Earth %s"%k)
			break


func _receive() -> void:
	var start_us := Time.get_ticks_usec()
	last_upload_us = 0
	for s in slots:
		if s.id==-1 or not WorkerThreadPool.is_task_completed(s.id):
			continue
		WorkerThreadPool.wait_for_task_completion(s.id)
		s.id = -1
		var t: Dictionary = s.result
		s.result = {}
		if t.is_empty() or t.key!=s.key:
			failed = true
			push_error("Earth tile job failed %s"%s.key)
			return
		if not want.has(s.key):
			stale += 1
			continue
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,t.mesh,[],{},
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT<<Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) |
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT<<Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) |
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT<<Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT))
		var node := MeshInstance3D.new()
		node.mesh = mesh
		var material := ShaderMaterial.new()
		material.shader = TERRAIN_SHADER
		material.set_shader_parameter("natural",natural)
		material.set_shader_parameter("drainage",drainage)
		material.set_shader_parameter("seed_shift",float(s.grid.noise.seed%4093)/4093.0)
		material.set_shader_parameter("anchor",t.origin)
		material.set_shader_parameter("phase",Vector3(fmod(t.origin.x,4096),fmod(t.origin.y,4096),fmod(t.origin.z,4096)))
		node.material_override = material
		node.transform = frame.affine_inverse()*Transform3D(Basis.IDENTITY,t.origin)
		node.visible = false
		add_child(node)
		t.node = node
		t.area = 1.0/(1<<(2*mini(s.key.y,Grid.LAST)))
		t.kids = [] if s.key.y==Grid.DETAIL else Grid.children(s.key)
		t.split = false
		t.mix = 0.0
		t.blend = -1.0
		t.edge_blend = Vector4.ONE
		t.used = Time.get_ticks_msec()
		t.bodies = []
		t.collider = null
		t.tris = t.mesh[Mesh.ARRAY_INDEX].size()/3
		tiles[s.key] = t
		published += 1
		last_upload_us = Time.get_ticks_usec()-start_us
		max_upload_us = maxi(max_upload_us,last_upload_us)
		if last_upload_us>1600:
			break


func _show(t: Dictionary, weight: float) -> void:
	if t.blend!=weight:
		t.node.material_override.set_shader_parameter("blend",weight)
		t.blend = weight
	if not t.node.visible: t.node.visible = true
	triangles += t.tris
	shown += 1
	coverage += t.area
	depth = maxi(depth,t.key.y)
	if t.key.y==Grid.DETAIL:
		detailed += 1
		if weight>=1.0:
			_activate(t)
		else:
			_suspend(t)


func _neighbour_weight(k: Vector4i) -> float:
	# Across a rotated cube boundary the visual skirts remain the fallback.
	if k.z<0 or k.w<0 or k.z>=1<<k.y or k.w>=1<<k.y:
		return 1.0
	if not tiles.has(k): return 0.0
	return smoothstep(0,1,tiles[k].mix)


# Match each outer edge to the adjacent family's progress. If the neighbour
# is still coarse, the fine edge stays on the parent's actual triangles.
func _match_edges(t: Dictionary, parent: Vector4i) -> void:
	var x: int = t.key.z&1
	var y: int = t.key.w&1
	var limits := Vector4.ONE
	limits[x*2] = _neighbour_weight(parent+Vector4i(0,0,2*x-1,0))
	limits[y*2+1] = _neighbour_weight(parent+Vector4i(0,0,0,2*y-1))
	if limits!=t.edge_blend:
		t.edge_blend = limits
		t.node.material_override.set_shader_parameter("edge_blend",limits)


func _walk(t: Dictionary, dt: float, parent_weight: float) -> void:
	var refine := splits.has(t.key) and parent_weight>=1.0
	if t.key.y==Grid.LAST and not t.split and t.edge_blend!=Vector4.ONE:
		refine = false
	if t.key.y==Grid.LAST and t.split and not refine and t.mix==1.0:
		if unload_budget==0:
			refine = true
		else:
			unload_budget -= 1
	if refine and not t.split and t.kids.all(func(k):return tiles.has(k)):
		t.split = true
		t.node.visible = false
		transitions += 1
	if not t.split:
		_show(t,parent_weight)
		return
	# Collapse descendants first. An active family can never lose a sibling.
	var can_shrink := true
	for k in t.kids:
		if tiles[k].split:
			can_shrink = false
	var prev: float = t.mix
	if refine or can_shrink:
		t.mix = move_toward(prev,1.0 if refine else 0.0,minf(.066,dt/DURATION))
	if prev!=t.mix: morphing += 1
	if prev!=t.mix:
		max_blend_step = maxf(max_blend_step,absf(smoothstep(0,1,t.mix)-smoothstep(0,1,prev)))
	if not refine and t.mix<=0.0 and can_shrink:
		for k in t.kids:
			_suspend(tiles[k])
			tiles[k].node.visible = false
		t.split = false
		transitions += 1
		_show(t,parent_weight)
		return
	var weight := smoothstep(0,1,t.mix)
	for k in t.kids:
		if t.key.y==Grid.LAST-1 or (drainage and t.key.y>=11 and t.key.y<Grid.LAST-1):
			_match_edges(tiles[k],t.key)
		_walk(tiles[k],dt,weight)


func _activate(t: Dictionary) -> void:
	if not t.collider:
		if last_collider_us>=1800: return
		var before := Time.get_ticks_usec()
		t.collider = Node3D.new()
		t.node.add_child(t.collider)
		var stones := MultiMeshInstance3D.new()
		var m := MultiMesh.new()
		m.transform_format = MultiMesh.TRANSFORM_3D
		m.mesh = stone_mesh
		m.instance_count = t.gravel.size()
		for i in t.gravel.size():
			m.set_instance_transform(i,t.gravel[i])
		stones.multimesh = m
		stones.material_override = stone
		t.node.add_child(stones)
		t.stones = stones
		last_collider_us += Time.get_ticks_usec()-before
		max_collider_us = maxi(max_collider_us,last_collider_us)
		collider_count += 1
	t.stones.visible = true
	if t.collider.process_mode!=Node.PROCESS_MODE_INHERIT:
		t.collider.process_mode = Node.PROCESS_MODE_INHERIT
	while t.collider.get_child_count()<t.shapes.size():
		if last_collider_us>=1800:
			return
		var before := Time.get_ticks_usec()
		var ground := StaticBody3D.new()
		var hit := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(t.shapes[t.collider.get_child_count()])
		hit.shape = shape
		ground.add_child(hit)
		t.collider.add_child(ground)
		last_collider_us += Time.get_ticks_usec()-before
		max_collider_us = maxi(max_collider_us,last_collider_us)
	if t.bodies.size()<t.pieces.size() and spawn_budget>0:
		spawn_budget -= 1
		var i: int = t.bodies.size()
		var piece: Dictionary = t.pieces[i].duplicate()
		if states.has(t.key) and i<states[t.key].size():
			piece.merge(states[t.key][i],true)
		piece.pose = t.node.transform*piece.pose
		piece.v = t.node.basis*piece.v
		piece.spin = t.node.basis*piece.spin
		var b := Stone.new()
		b.setup("talus/%s/%d"%[t.key,i],piece,9.80665,stone)
		add_child(b)
		t.bodies.append(b)
	for b in t.bodies:
		active += 1
		contacts += b.contacts


func _suspend(t: Dictionary) -> void:
	if not t.collider or t.collider.process_mode==Node.PROCESS_MODE_DISABLED:
		return
	t.stones.visible = false
	t.collider.process_mode = Node.PROCESS_MODE_DISABLED
	if t.bodies.is_empty():
		return
	var poses: Array = states.get(t.key,[])
	var local: Transform3D = t.node.transform.affine_inverse()
	for i in t.bodies.size():
		var b: Stone = t.bodies[i]
		var state := {"pose":local*b.transform,"v":local.basis*b.linear_velocity,"spin":local.basis*b.angular_velocity}
		if poses.size()<=i: poses.append(state)
		else: poses[i] = state
		remove_child(b)
		b.queue_free()
	t.bodies.clear()
	states.erase(t.key)
	states[t.key] = poses
	if states.size()>256:
		states.erase(states.keys()[0])


var spawn_budget := 0
var unload_budget := 0


func update_view(up: Vector3, height: float, dt: float) -> void:
	focus = up
	altitude = height
	var now := Time.get_ticks_msec()
	if last_plan<0 or now-last_plan>=90 or (pending.is_empty() and not ready_world):
		_refresh(now)
	_receive()
	_launch()
	if not ready_world:
		ready_world = roots.all(func(k):return tiles.has(k))
		if not ready_world: return
	triangles = 0
	shown = 0
	coverage = 0.0
	morphing = 0
	active = 0
	contacts = 0
	depth = 0
	detailed = 0
	last_collider_us = 0
	spawn_budget = 1
	unload_budget = 1
	for k in roots:
		_walk(tiles[k],dt,1.0)


func _exit_tree() -> void:
	for s in slots:
		if s.id!=-1:
			WorkerThreadPool.wait_for_task_completion(s.id)
			s.id = -1
