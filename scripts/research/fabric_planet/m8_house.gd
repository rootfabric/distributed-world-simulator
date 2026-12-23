extends Node3D
## Two independent bays. Index = bay * 4 + level * 2 + side (front/back).
const Wall = preload("res://scripts/research/fabric_planet/m8_wall.gd")
const Slab = Wall.S
const Debris = Wall.Target.Debris
const HEIGHT := 3.24
const SPAN := 4.8
const THICK := 0.24
const DECK_KG := 6.0*SPAN*THICK*2400
const DECK_COLOR := Color("729493")
var end_color := Color("c59e72")
var deck_color := DECK_COLOR
var fragment_color := Color("a39786")
var walls: Array[Wall] = []
var decks := {}
var ends := {}
var debris := Debris.new()
var stock := 0.0
var visits := 0
var hits := 0
var broken_walls := 0
var deck_losses := 0
var last := {}
var pending := []
var frames := 0
var pending_mass := 0.0


func deck_mass() -> float:
	return DECK_KG*(debris.density/2400.0)


func _deck_weight(_key: int) -> float:
	return deck_mass()


func setup(cache: Dictionary) -> void:
	add_child(debris)
	debris.color = Color("a39786")
	for i in 8:
		var w := Wall.new()
		w.position = Vector3((i/4-1)*6+6*(i%2),i%4/2*HEIGHT,(1-2*(i%2))*(SPAN/2-Slab.D))
		if i%2:
			w.rotation.y = PI
		add_child(w)
		w.setup(cache)
		walls.append(w)
		stock += w.slab.mass
		if i%2==0:
			_deck(i/2)
			_end_panel(i/2)
			stock += deck_mass()
	for i in 8:
		walls[i].loaded(_load(i))


# Non-bearing gables hang outside the slab edge. The lower doorway
# opens onto the ground. The upper window has a sill.
func _end_panel(key: int,side := 0) -> void:
	if side==0:
		side = (key/2)*2-1
	var body := StaticBody3D.new()
	body.position = Vector3(6.10*side,(key%2)*HEIGHT,0)
	var parts := [
		AABB(Vector3(-0.08,0,-2.39),Vector3(0.16,2.97,1.66)),
		AABB(Vector3(-0.08,0,0.73),Vector3(0.16,2.97,1.66)),
		AABB(Vector3(-0.08,2.20,-0.73),Vector3(0.16,0.77,1.46))]
	if key%2:
		parts.append(AABB(Vector3(-0.08,0,-0.73),Vector3(0.16,0.94,1.46)))
	var kg := 0.0
	for box in parts:
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = box.size
		col.shape = shape
		col.position = box.get_center()
		body.add_child(col)
		var view := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = box.size
		var mat := StandardMaterial3D.new()
		mat.albedo_color = end_color
		mesh.material = mat
		view.mesh = mesh
		view.position = col.position
		body.add_child(view)
		kg += box.get_volume()*debris.density
	ends[key] = {"body":body,"kg":kg,"parts":parts}
	stock += kg
	add_child(body)


func _deck_segments() -> int:
	return 3


func _deck(key: int) -> void:
	var body := StaticBody3D.new()
	body.position = Vector3((key/2)*6-3,(key%2+1)*HEIGHT-THICK/2,0)
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(6,THICK,SPAN)
	col.shape = shape
	body.add_child(col)
	var count := _deck_segments()
	for strip in count:
		var view := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(6.0/count-(0.014 if count>1 else 0.0),THICK,SPAN)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = deck_color
		mesh.material = mat
		view.mesh = mesh
		view.position.x = (strip-(count-1)*0.5)*6.0/count
		body.add_child(view)
	add_child(body)
	decks[key] = body


# A simply supported horizontal deck shares its weight equally.
# Each continuous line of wall transmits the reaction from above.
func _load(i: int) -> float:
	var key := i/2
	var kg := deck_mass()/2 if decks.has(key) else 0.0
	if key%2==0 and ends.has(key+1):
		kg += ends[key+1].kg/2
	if key%2==0 and walls[i+2].live:
		kg += walls[i+2].slab.mass+_load(i+2)
	return kg


func _course(row: int) -> float:
	return float(row)


func _release_wall(i: int,crushed := false) -> void:
	var w := walls[i]
	w.detach()
	broken_walls += 1
	if w.slab.mass<=Slab.MARGIN:
		return
	if crushed:
		# Compressive failure separates the web and sill into short blocks.
		# Clip existing intervals so neither windows nor craters gain material.
		for y in 3:
			for x in 4:
				var block := AABB(Vector3(x*1.5,_course(y),0),Vector3(1.5,_course(y+1)-_course(y),Slab.D))
				var parts := []
				for box in w.slab.boxes:
					var piece := block.intersection(box)
					if piece.get_volume()>1e-10:
						parts.append(piece)
				if parts.is_empty():
					continue
				var sign_z := 1 if y%2==0 else -1
				_queue(parts,w.transform,w.basis*Vector3((x-1.5)*0.35,0,sign_z*2.4),
					w.basis*Vector3(sign_z*1.6,0,0.14*(x-1)))
		return
	# Give the fractured façade a small outward tipping impulse.
	_queue(w.slab.boxes,w.transform,w.basis.z*1.7,Vector3(w.basis.z.z*1.3,0,0))


func _queue_fallen(group: Array,w: Wall) -> void:
	_queue(group,w.transform.translated_local(Vector3.FORWARD*0.34),-w.basis.z*1.4,Vector3(0.32,0,0.1))


func _queue_panel(parts: Array,body: StaticBody3D,kick: Vector3,spin: Vector3,tint: Color) -> void:
	_queue(parts,body.transform,kick,spin,tint)


func _queue(parts: Array,pose: Transform3D,kick: Vector3,spin: Vector3,tint := Color.TRANSPARENT) -> void:
	pending.append([parts,pose,kick,spin,fragment_color if tint==Color.TRANSPARENT else tint])
	for b in parts:
		pending_mass += b.get_volume()*debris.density


func _drop_strips(key: int,side: int) -> void:
	var at: Transform3D = decks[key].transform
	decks[key].free()
	decks.erase(key)
	deck_losses += 1
	for k in 3:
		var shape := AABB(Vector3(k*2-3,-THICK/2,-SPAN/2),Vector3(2,THICK,SPAN))
		_queue([shape],at,Vector3(0,0,side*0.32),Vector3(side*0.65,0,0),deck_color)


func _drop(key: int,side: int) -> void:
	_drop_strips(key,side)
	if key%2==0:
		var g: Dictionary = ends[key+1]
		var outward := Vector3.RIGHT*(key-1)
		_queue(g.parts,g.body.transform,outward*1.1,Vector3(0,0,-outward.x),Color("c59e72"))
		g.body.free()
		ends.erase(key+1)


func _resolve(index: int) -> void:
	# Top-down reactions, then propagate a failed seat upwards. The other
	# bay has no load path to this one and is never visited.
	var base := index/4*4
	var failed := -1
	for level in [1,0]:
		var i: int = base+2*level+index%2
		var w := walls[i]
		if not w.live:
			continue
		visits += 1
		if w.loaded(_load(i)):
			failed = i
			break
	if failed<0:
		return
	var side := 1-2*(failed%2)
	_release_wall(failed,true)
	for key in range(failed/2,base/2+2):
		if decks.has(key):
			_drop(key,side)
		if key%2==0:
			for upper in [base+2,base+3]:
				if walls[upper].live:
					_release_wall(upper)
	for i in range(base,base+4):
		if walls[i].live:
			visits += 1
			walls[i].loaded(_load(i))


func busy() -> bool:
	return not pending.is_empty() or not debris.active.is_empty()


func impact(i: int,p: Vector2,joules: float) -> bool:
	return not busy() and _strike_wall(i,p,joules)


func _queue_chip(group: Array,w: Wall,p: Vector2) -> void:
	var dx: float = group[0].get_center().x-p.x
	_queue(group,w.transform.translated_local(Vector3.BACK*0.36),
		w.basis*Vector3(signf(dx)*2.1,1.1,3.1),Vector3(0.8,0.27,-0.65))


func _strike_wall(i: int,p: Vector2,joules: float) -> bool:
	if i<0 or i>=walls.size() or not walls[i].live:
		return false
	var w := walls[i]
	var s := w.slab
	var start := Time.get_ticks_usec()
	if not s.strike(p,joules):
		return false
	var model := Time.get_ticks_usec()
	hits += 1
	if not busy():
		frames = 0
	var old := visits
	w.measure()
	_resolve(i)
	var solved := Time.get_ticks_usec()
	var dirty := w.refresh() if w.live else 0
	var geo := Time.get_ticks_usec()
	for group in s.fallen:
		_queue_fallen(group,w)
	for group in s.chips:
		_queue_chip(group,w,p)
	s.fallen.clear()
	s.chips.clear()
	last = {"wall":i,"tiles":dirty,"supports":visits-old,"model":model-start,
		"solve":solved-model,"geometry":geo-solved,"impact":Time.get_ticks_usec()-start,
		"ratio":w.ratio,"no_section":w.area<=0,"released":pending.size(),"decks":deck_losses,"walls":broken_walls}
	return true


func _launch(job: Array) -> void:
	debris.launch(job[0],job[1],job[2],job[4])


func step(_dt: float) -> void:
	frames += 1
	# Release all structural members together so they collide immediately.
	# The bodies enter the solver on the tick after the static rebuild.
	if not pending.is_empty():
		for job in pending:
			_launch(job)
			debris.active.back().body.angular_velocity = job[3]
			debris.active.back().start_y = debris.active.back().body.position.y
		pending.clear()
		pending_mass = 0.0
	else:
		debris.tick()


func balance() -> float:
	var kg := decks.size()*deck_mass()+debris.total()+pending_mass
	for g in ends.values():
		kg += g.kg
	for w in walls:
		kg += w.slab.dust_kg
		if w.live:
			kg += w.slab.mass
	return stock-kg
