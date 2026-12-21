extends "res://scripts/research/fabric_planet/crash_rig.gd"
const Cage = preload("crash_cage.gd")
const STATES := ["Целый", "Упругость", "Вмятина", "Изгиб", "Отрыв"]
const MaterialSpec = preload("crash_material.gd")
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
		else:
			c.shape = cells[id].active_surface
			_place(id)


func _place(id: int) -> void:
	var col: CollisionShape3D = shapes[id]
	var body: Chunk = col.get_parent()
	var cell: Cage = cells[id]
	col.position = stock.parts[id].at-body.pivot+cell.spring*0.5
	if cell.update_compression():
		col.shape = cell.active_surface
		if visuals:
			visuals[id].apply_spring(cell.compression)
	if visuals:
		visuals[id].position = col.position
		if cell.tyre:
			visuals[id].place_rim(cell.shift+cell.spring*0.5)


func step(dt: float) -> void:
	for id in springs.keys():
		if not cells[id].relax(dt):
			springs.erase(id)
		_place(id)
	super.step(dt)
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
	for id in patches:
		var patch: Dictionary = patches[id]
		var cell: Cage = cells[id]
		var share: float = work*patch.weight/weight
		var mat := cell.material
		var incoming: float = 0.275*patch.speed*patch.speed
		var specific := cell.transmitted(incoming,normal)
		var transmitted := share*(specific/incoming)
		absorbed += share-transmitted
		cell.compress(normal,patch.speed)
		springs[id] = true
		peak_spring = maxf(peak_spring,cell.spring.length())
		cell.severity = maxi(cell.severity,1)
		if cell.tyre:
			peak_tyre = maxf(peak_tyre,cell.peak_compression)
		if specific>mat.dent:
			cell.indent(patch.point,normal,clampf((specific-mat.dent)/(mat.bend-mat.dent),0,1))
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
		if specific>mat.tear and id!=b.ids[0]:
			var residual: float = transmitted*(1.0-mat.tear/specific)
			joint_work += residual
			wear[id] = minf(1.0,wear[id]+residual/stock.parts[id].work)
			if wear[id]>=1.0:
				broken.append(id)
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
	if updates:
		_recenter(b)
	else:
		for id in patches:
			_place(id)
	rebuilds += updates
	peak_stage = maxi(peak_stage,stage)
	stages[stage] += 1
	hits.append({"tick":ticks,"surface":main.surface,"part":main.id,"speed":main.speed,
		"work":work,"tyre_work":absorbed,"joint_work":joint_work,"stage":stage,"patches":patches.keys(),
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
	var correction := mass_center/b.mass-b.pivot
	for id in b.ids:
		var cell: Cage = cells[id]
		cell.center -= correction
		stock.parts[id].at = cell.center+cell.shift
		_place(id)
