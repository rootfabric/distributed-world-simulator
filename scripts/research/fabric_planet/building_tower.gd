extends "res://scripts/research/fabric_planet/highrise.gd"
const Cut = preload("building_cut.gd")
const Bearing = preload("building_wall.gd")
const Steel = preload("building_steel.gd")
const PROFILES := {
	"stone":{"name":"Камень","strength":1.20,"stroke":0.0034,"end":"997961","deck":"ad967d","chips":"957966"},
	"concrete":{"name":"Бетон","strength":1.0,"stroke":0.0045,"end":"a7a59e","deck":"8a979a","chips":"ada79d"},
	"steel":{"name":"Сталь","strength":1.60,"stroke":0.025,"end":"577890","deck":"aac8d7","chips":"6e8faa"}
}
var dust := 0.0
var material_id: String
var profile: Dictionary


func _init(floors: int,id: String) -> void:
	super(floors)
	material_id = id
	profile = PROFILES[id]
	fragment_color = Color(profile.chips)
	deck_color = Color(profile.deck)
	end_color = Color(profile.end)
	if id=="steel":
		debris.density = Steel.Catalog.get_profile(id).density*Steel.FILL
	else:
		debris.density = Slab.RHO[int(id=="stone")]


func setup(cache: Dictionary) -> void:
	if not cache.has(material_id):
		cache[material_id] = {}
	super.setup(cache[material_id])


func _bearing(level: int) -> Wall:
	var w := Bearing.new()
	w.strength = (Wall.STRENGTH+(levels-1-level)*250000.0)*profile.strength
	match material_id:
		"steel":
			w.slab = Steel.new()
			w.shader = preload("building_steel.gdshader")
		"stone":
			w.slab = Slab.new(1)
			w.shader = preload("building_stone.gdshader")
	return w


# This range accepts another shot while older fragments are still moving.
# The slab and bearing are updated synchronously. Pending fragments are
# appended to the existing batch and the scheduler retains its clock.
func impact(i: int,p: Vector2,joules: float) -> bool:
	return _strike_wall(i,p,joules)


func _release_wall(i: int,crushed := false) -> void:
	# A torn steel panel drops as a shell, not a grid of crushed blocks.
	super._release_wall(i,crushed and material_id!="steel")


func _stroke() -> float:
	return profile.stroke


# A compound fragment wedged between static shapes may be pushed back
# and forth by penetration correction even with negligible velocity.
func _trapped(g: Dictionary) -> bool:
	var body: RigidBody3D = g.body
	if debris.frames<240 or g.touch<2 or body.linear_velocity.length_squared()>0.09:
		g.trapped = 0
		return false
	if not g.get("trapped",0):
		g.anchor_pose = body.transform
	var origin: Transform3D = g.anchor_pose
	if body.position.distance_to(origin.origin)>0.24 or body.quaternion.angle_to(origin.basis.get_rotation_quaternion())>0.72:
		g.trapped = 0
		return false
	g.trapped += 1
	if g.trapped<120 or body.angular_velocity.length_squared()>0.25:
		return false
	var supports := 0
	for other in body.get_colliding_bodies():
		if other is StaticBody3D:
			supports += 1
	return supports>=2


func balance() -> float:
	return super.balance()-dust


func _unload(group: Dictionary) -> void:
	var level: int = group.seat
	if level<0 or group.age<12 or not decks.has(level):
		return
	var weight := _shares(group.body.position.z)*float(group.kg)
	for ledger in [_parked,_standing]:
		if ledger.has(level):
			ledger[level] = (ledger[level]-weight).max(Vector2.ZERO)


func _wake_overlying(box: AABB) -> void:
	# Walk upward through contact candidates before changing parked indices.
	# Cache each compound bound once. Descending removals keep indices stable.
	var bounds: Array[AABB] = []
	for g in debris.parked:
		bounds.append(g.body.transform*Cut.bounds(g.parts))
	var pending_boxes: Array[AABB] = [box]
	var wake := {}
	while not pending_boxes.is_empty():
		var support: AABB = pending_boxes.pop_back()
		var reach := support.grow(0.05)
		for i in bounds.size():
			if wake.has(i) or bounds[i].get_center().y<=support.get_center().y:
				continue
			if reach.intersects(bounds[i]):
				wake[i] = true
				pending_boxes.append(bounds[i])
	for i in range(bounds.size()-1,-1,-1):
		if wake.has(i):
			_unload(debris.parked[i])
			debris.unpark(i)
			_monitor(debris.active.back())


func _recut(hit: Dictionary,ray: Vector3,energy: float) -> void:
	var active: bool = hit.kind=="active"
	var groups: Array = debris.active if active else debris.parked
	var g: Dictionary = groups.pop_at(hit.key)
	var pose: Transform3D = g.body.transform
	var local: Vector3 = g.body.to_local(hit.at)
	var velocity := Vector3.ZERO
	var spin := Vector3.ZERO
	if active:
		velocity = g.body.linear_velocity
		spin = g.body.angular_velocity
		_watch.remove_at(hit.key)
	else:
		_unload(g)
	g.body.free()
	var pieces := Cut.partition(g.parts,local,energy>=100000)
	if pieces.is_empty():
		dust += g.kg
	else:
		debris.splits += 1
		var kick := minf(7.0,sqrt(energy*0.24/g.kg))
		for parts in pieces:
			var away: Vector3 = pose.basis*(Cut.bounds(parts).get_center()-local)
			var launch := velocity+(ray+away.normalized()*0.7+Vector3.UP*0.3)*kick
			debris.launch(parts,pose,launch,g.color)
			var piece: Dictionary = debris.active.back()
			piece.body.linear_velocity += spin.cross(piece.body.position-pose.origin)
			piece.body.angular_velocity = spin+ray.cross(away.normalized())*1.3
			_monitor(piece)
	if not active:
		_wake_overlying(pose*Cut.bounds(g.parts))
	_reactions()


func strike_visible(hit: Dictionary,ray: Vector3,energy: float) -> String:
	var key: int = hit.key
	match hit.kind:
		"wall":
			return "Стена" if impact(key,hit.point,energy) else "Пролёт"
		"active","parked":
			var before := dust
			_recut(hit,ray,energy)
			return "Крошка" if dust>before else "Раскол обломка"
		"end","deck":
			var is_deck: bool = hit.kind=="deck"
			var body: StaticBody3D = decks[key] if is_deck else ends[key].body
			var kg: float = deck_mass() if is_deck else ends[key].kg
			var work: float = body.get_meta("damage_j",0.0)+energy
			var limit: float = kg*profile.strength*(36.0 if material_id=="steel" else 3.0)
			if work<limit:
				body.set_meta("damage_j",work)
				return "Повреждение %d%%" % roundi(100*work/limit)
			if is_deck:
				_release_above(key,int(hit.at.z<global_position.z))
				return "Срыв перекрытия"
			var panel: Dictionary = ends[key]
			_queue(panel.parts,body.transform,ray*2.5,Vector3(0,0,1.0),end_color)
			body.free()
			ends.erase(key)
			_reactions()
			return "Срыв торца"
	return "Пролёт"
