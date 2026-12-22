extends "res://scripts/research/fabric_planet/crash_rig.gd"
const Cage = preload("crash_cage.gd")
const STATES := ["Целый", "Упругость", "Вмятина", "Изгиб", "Отрыв"]
const MaterialSpec = preload("crash_material.gd")
const Layers = preload("crash_layers.gd")
var layers: Layers
var launch_pose: Transform3D
var materials := true
var tyre_mode := MaterialSpec.Tyre.STANDARD
var peak_tyre := 0.0
var tyre_set := 0.0
var rim_set := 0.0
var shell_set := 0.0
var cells := {}
var shapes := {}
var springs := {}
var stages := [0,0,0,0,0]
var peak_stage := 0
var peak_spring := 0.0
var permanent := 0.0
var rebuilds := 0
var heat := false
var frame_bend := 0.0


func setup(kind: int, altitude: float, force: Vector3, tilt: Vector3, barrier: bool) -> void:
	super.setup(kind,altitude,force,tilt,barrier)
	if layers:
		layers.compile(stock,cells)
		launch_pose = bodies[0].transform


func _spawn(ids: Array, frame: Transform3D, velocity: Vector3, omega: Vector3, frozen: bool) -> void:
	super._spawn(ids,frame,velocity,omega,frozen)
	var b: Chunk = bodies.back()
	b.deformable = true
	# Replacing a shape can reorder Godot shape indices. Resolve the entire
	# owner table before the first replacement and use stable owner IDs.
	for i in ids.size():
		var owner_id := b.shape_find_owner(i)
		b.part_by_owner[owner_id] = ids[i]
		shapes[ids[i]] = b.shape_owner_get_owner(owner_id)
	for id in ids:
		var c: CollisionShape3D = shapes[id]
		if not cells.has(id):
			cells[id] = Cage.new(stock.parts[id],c.shape,materials,tyre_mode)
			if visuals:
				visuals[id].prepare(cells[id],heat)
		else:
			c.shape = cells[id].active_surface
			_place(id)


func _place(id: int) -> void:
	var col: CollisionShape3D = shapes[id]
	var body: Chunk = col.get_parent()
	var cell: Cage = cells[id]
	col.position = stock.parts[id].at-body.pivot+cell.spring*0.5
	if layers and id<layers.original:
		var r: Dictionary = layers.records[id]
		col.position.y += r.stroke
		if r.kind=="bumper":
			col.position.x -= stock.parts[id].side*r.insert_travel*r.insert/r.insert_limit
		col.rotation.x = r.camber
		if visuals:
			visuals[id].rotation.x = r.camber
	if cell.update_compression():
		col.shape = cell.active_surface
		if visuals:
			visuals[id].apply_spring(cell.compression)
	if visuals:
		visuals[id].position = col.position
		if cell.tyre:
			visuals[id].place_rim(cell.shift+cell.spring*0.5)


func step(dt: float) -> void:
	if layers and layers.moving:
		layers.advance(dt,_place)
	for id in springs.keys():
		if not cells[id].relax(dt):
			springs.erase(id)
		_place(id)
	super.step(dt)
	if not flying and layers:
		for id in layers.moving.keys():
			layers.release(id)
			_place(id)
	if not flying and springs:
		for id in springs:
			cells[id].spring = Vector3.ZERO
			cells[id].rate = Vector3.ZERO
			_place(id)
		springs.clear()


func _impact(b: Chunk) -> void:
	# Collapse repeated contact samples of the same shape into a single patch.
	var main: Dictionary = b.impacts[0]
	for hit in b.impacts:
		if hit.speed>main.speed:
			main = hit
	var patches := {}
	for hit in b.impacts:
		if hit.surface!=main.surface:
			continue
		if not patches.has(hit.id):
			patches[hit.id] = {"point":Vector3.ZERO,"count":0,"speed":0.0}
		var patch: Dictionary = patches[hit.id]
		patch.point += hit.point
		patch.count += 1
		patch.speed = maxf(patch.speed,hit.speed)
	b.impacts.clear()
	var normal: Vector3 = main.normal.normalized()
	var work: float = 0.275*b.mass*main.speed*main.speed
	var loaded: bool = payload!=null and b.ids[0]==0
	var shell_work := work
	if loaded:
		shell_work *= (b.mass-payload.kg)/b.mass
	var weight := 0.0
	var centroid := Vector3.ZERO
	for id in patches:
		var patch: Dictionary = patches[id]
		patch.point /= patch.count
		patch.weight = sqrt(stock.parts[id].kg)*pow(patch.speed/main.speed,2)
		weight += patch.weight
		centroid += patch.point*patch.weight
	centroid /= weight
	var stage := 1
	var broken := []
	var bend_ratio := 0.0
	var absorbed := 0.0
	var joint_work := 0.0
	var layer_work := 0.0
	for id in patches:
		var patch: Dictionary = patches[id]
		var cell: Cage = cells[id]
		var share: float = shell_work*patch.weight/weight
		var mat := cell.material
		var incoming: float = 0.275*patch.speed*patch.speed
		var specific := cell.transmitted(incoming,normal)
		var transmitted := share*(specific/incoming)
		absorbed += share-transmitted
		cell.compress(normal,patch.speed)
		var outer := specific
		if layers:
			var old := transmitted
			specific = layers.route(id,specific,normal,cell,b.ids,id==b.ids[0],share/incoming,stock)
			transmitted = share*(specific/incoming)
			layer_work += old-transmitted
			if id>=layers.original or layers.records[id].kind!="panel":
				outer = specific
		springs[id] = true
		peak_spring = maxf(peak_spring,cell.spring.length())
		cell.severity = maxi(cell.severity,1)
		if cell.tyre:
			peak_tyre = maxf(peak_tyre,cell.peak_compression)
		if outer>mat.dent:
			cell.indent(patch.point,normal,clampf((outer-mat.dent)/(mat.bend-mat.dent),0,1))
			if cell.tyre:
				tyre_set = maxf(tyre_set,cell.local_depth)
				rim_set = maxf(rim_set,cell.rim_depth)
			if stock.parts[id].material==MaterialSpec.Kind.SHEET:
				shell_set = maxf(shell_set,cell.local_depth)
			if cell.changed:
				cell.severity = maxi(cell.severity,2)
				stage = maxi(stage,2)
		if specific>mat.bend:
			bend_ratio += minf(1.0,(specific-mat.bend)/(mat.tear-mat.bend))/patches.size()
		if layers and id!=b.ids[0]:
			joint_work += layers.joint_load(id,specific,transmitted,mat.tear,normal,stock.parts[id].work,wear)
			if wear[id]>=1.0:
				broken.append(id)
		elif specific>mat.tear and id!=b.ids[0]:
			var residual: float = transmitted*(1.0-mat.tear/specific)
			joint_work += residual
			wear[id] = minf(1.0,wear[id]+residual/stock.parts[id].work)
			if wear[id]>=1.0:
				broken.append(id)
	var inner_work := 0.0
	var shifted := false
	if loaded:
		var before := payload.moment
		var transmission := clampf(1.0-(absorbed+layer_work)/shell_work,0.0,1.0)
		var specific := (work-shell_work)/payload.kg*(0.32+0.68*transmission)
		inner_work = payload.impact(centroid-stock.parts[0].at,normal,specific,stock.span)
		shifted = before!=payload.moment
	if bend_ratio>0.0 and (b.ids.size()>1 or cells[b.ids[0]].tyre.is_empty()):
		var span := stock.span if b.ids[0]==0 else Vector3(stock.parts[b.ids[0]].size).length()
		# A coherent bend across attached parts follows the load-bearing root.
		var root_cell: Cage = cells[b.ids[0]]
		var amount := 0.075*span*sqrt(bend_ratio)*root_cell.material.flex
		for id in b.ids:
			var cell: Cage = cells[id]
			var before := cell.offsets.duplicate()
			cell.bend(centroid,normal,span*0.68,amount)
			if cell.offsets!=before:
				if id==0:
					for j in Cage.N:
						frame_bend = maxf(frame_bend,cell.offsets[j].distance_to(before[j]))
				cell.severity = maxi(cell.severity,3)
				stage = 3
	if layers:
		for id in layers.pending:
			if id in b.ids and id!=b.ids[0]:
				wear[id] = 1.0
				broken.append(id)
		for id in broken:
			layers.release(id)
	for id in broken:
		cells[id].severity = 4
		stage = 4
	var updates := 0
	for id in b.ids:
		var cell: Cage = cells[id]
		if cell.changed:
			cell.rebuild()
			if not broken:
				shapes[id].shape = cell.surface
			permanent = maxf(permanent,maxf(cell.depth,cell.rim_depth))
			updates += 1
			if visuals:
				visuals[id].apply_cage(cell,heat)
	if updates or shifted:
		_recenter(b)
	else:
		for id in patches:
			_place(id)
	if layers:
		if visuals:
			for id in layers.panes:
				if layers.records[id].glass>0.0 and not layers.records[id].gone:
					visuals[id].crack(stock.parts[id])
		for id in layers.pending:
			if id in broken:
				_shatter(b,id,broken)
		layers.pending.clear()
	rebuilds += updates
	peak_stage = maxi(peak_stage,stage)
	stages[stage] += 1
	hits.append({"tick":ticks,"surface":main.surface,"part":main.id,"speed":main.speed,
		"work":work,"inner_work":inner_work,"tyre_work":absorbed,"layer_work":layer_work,"joint_work":joint_work,"stage":stage,"patches":patches.keys(),
		"rebuilds":updates,"broken":broken})
	if broken:
		_separate(b,main,broken)


func _recenter(b: Chunk) -> void:
	# Rest positions are material coordinates. Move joint anchors with the
	# new centres, keeping the component COM fixed in world space.
	var mass_center := Vector3.ZERO
	for id in b.ids:
		var cell: Cage = cells[id]
		mass_center += (cell.center+cell.shift)*stock.parts[id].kg
	if payload and b.ids[0]==0:
		mass_center += (cells[0].center+cells[0].shift)*payload.kg+payload.moment
	var correction := mass_center/b.mass-b.pivot
	for id in b.ids:
		var cell: Cage = cells[id]
		cell.center -= correction
		stock.parts[id].at = cell.center+cell.shift
		_place(id)
	if payload and b.ids[0]==0:
		_update_inertia(b)


func _shatter(b: Chunk, id: int, broken: Array) -> void:
	# Replace the leaf by three equal-mass fragments only after glass failure.
	var part: Dictionary = stock.parts[id]
	var at: Vector3 = part.at
	var size: Vector3 = part.size
	var axis := Vector3.ZERO
	axis[size.max_axis_index()] = 1.0
	part.size = size*(Vector3.ONE-axis*(2.0/3))*0.91
	part.kg /= 3
	part.style = "shard"
	part.title = "Осколок"
	cells.erase(id)
	springs.erase(id)
	layers.records[id].gone = true
	layers.shattered += 1
	layers.shards += 3
	if visuals:
		visuals[id].free()
		visuals[id] = _shard_visual(b,part.size)
	for side in [-1,1]:
		var leaf: Dictionary = part.duplicate()
		leaf.at = at+axis*size*side/3
		leaf.parent = id
		var index := stock.parts.size()
		stock.parts.append(leaf)
		wear.append(1.0)
		b.ids.append(index)
		broken.append(index)
		if visuals:
			visuals.append(_shard_visual(b,part.size))


func _shard_visual(b: Chunk, size: Vector3) -> Node3D:
	var panel := preload("crash_panel.gd").new()
	b.add_child(panel)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mesh.mesh.size = size
	mesh.material_override = StandardMaterial3D.new()
	mesh.material_override.albedo_color = Color("5ab3ce")
	panel.add_child(mesh)
	return panel


func service() -> int:
	if not layers or flying:
		return 0
	var count := 0
	for id in layers.bumpers:
		if layers.replace_insert(id,wear):
			_place(id)
			count += 1
	return count


func relaunch() -> bool:
	# Return a still assembled specimen to the jig without discarding damage.
	if not layers or flying or ticks==0 or bodies.size()!=1:
		return false
	var body: Chunk = bodies[0]
	body.transform = launch_pose
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.incoming = Vector3.ZERO
	body.prior = Vector3.ZERO
	body.spin = Vector3.ZERO
	body.loading.clear()
	body.impacts.clear()
	body.sleeping = false
	anchors.clear()
	hits.clear()
	ticks = 0
	launch()
	return true
