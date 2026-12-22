extends "res://scripts/research/fabric_planet/highrise.gd"
const FragmentPanel = preload("rubble_panel.gd")
const Bend = preload("rubble_bend.gd")
const Cut = preload("building_cut.gd")
const Bearing = preload("building_wall.gd")
const Steel = preload("building_steel.gd")
const PROFILES := {
	"stone":{"name":"Камень","strength":1.20,"stroke":0.0034,"end":"997961","deck":"ad967d","chips":"957966"},
	"concrete":{"name":"Бетон","strength":1.0,"stroke":0.0045,"end":"a7a59e","deck":"8a979a","chips":"ada79d"},
	"steel":{"name":"Сталь","strength":1.60,"stroke":0.025,"end":"577890","deck":"aac8d7","chips":"6e8faa"}
}
var pile := preload("rubble_pile.gd").new()
var clashes := preload("rubble_contacts.gd").new()
var bends := 0
var dust := 0.0
var material_id: String
var profile: Dictionary


func _init(floors: int,id: String) -> void:
	super(floors)
	material_id = id
	debris.material_id = id
	debris.pile = pile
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
	for body in decks.values():
		_finish(body,_deck_parts())
	for end in ends.values():
		_finish(end.body,end.parts)


func _finish(body: StaticBody3D,parts: Array) -> void:
	# Use the same material coordinates before release, in flight and at rest.
	for node in body.get_children():
		if node is MeshInstance3D:
			node.free()
	var panel: FragmentPanel = FragmentPanel.blank(material_id,parts)
	var surface := FragmentPanel.Grid.new()
	surface.compile(panel,panel.source,{},-1)
	surface.attach(body)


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


func _course(row: int) -> float:
	# Compression blocks must end on column boundaries.
	return roundf(row/Slab.P)*Slab.P


func _release_wall(i: int,crushed := false) -> void:
	var old := pending.size()
	super._release_wall(i,crushed and material_id!="steel")
	for k in range(old,pending.size()):
		pending[k].append(FragmentPanel.new(walls[i].slab,pending[k][0]))


func _queue_fallen(group: Array,w: Wall) -> void:
	super._queue_fallen(group,w)
	pending.back().append(FragmentPanel.new(w.slab,group).snapshot())


func _queue_chip(group: Array,w: Wall,p: Vector2) -> void:
	super._queue_chip(group,w,p)
	pending.back().append(FragmentPanel.new(w.slab,group).snapshot(true))


func _launch(job: Array) -> void:
	if job.size()==5:
		super._launch(job)
		return
	_launch_panel(job[5],job[0],job[1],job[2],job[4])


func _launch_panel(panel: FragmentPanel,parts: Array,pose: Transform3D,kick: Vector3,tint: Color) -> void:
	debris.launch_piece(parts,pose,kick,tint,panel)
	debris.active.back().panel = panel


func _deck_segments() -> int:
	return 1


func _deck_parts() -> Array:
	var size := Vector3(6,THICK,SPAN)
	return [AABB(-size/2,size)]


# Losing a bearing releases the panel. Only actual damage can divide it.
func _drop_strips(key: int,side: int) -> void:
	var body: StaticBody3D = decks[key]
	_queue_panel(_deck_parts(),body,Vector3(0,0,side*0.32),Vector3(side*0.65,0,0),deck_color)
	body.free()
	decks.erase(key)
	deck_losses += 1


func _queue_panel(parts: Array,body: StaticBody3D,kick: Vector3,spin: Vector3,tint: Color) -> void:
	if not body.has_meta("panels"):
		_queue(parts,body.transform,kick,spin,tint)
		pending.back().append(FragmentPanel.blank(material_id,parts))
		return
	for panel: FragmentPanel in body.get_meta("panels"):
		var group := panel.parts()
		_queue(group,body.transform,kick,spin,tint)
		pending.back().append(panel.child(panel.source,panel.spans))


func _panel_damage(panel: FragmentPanel,local: Vector3,direction: Vector3,energy: float,kg: float,contact: bool) -> Dictionary:
	var result := panel.strike(local,energy,direction)
	if result.is_empty():
		return {}
	if result.action=="Изгиб стали":
		bends += 1
	if result.lost:
		debris.splits += 1
		# Release the largest plugs on a shot. Contact fines go to the mass
		# ledger instead of starting an unbounded cascade of tiny bodies.
		var s: Slab = result.slab
		if not contact:
			for group in s.chips.slice(0,2):
				result.panels.append(panel.child(s,group).snapshot(true))
		var kept := 0.0
		for piece: FragmentPanel in result.panels:
			for span in piece.spans:
				kept += piece.box_at(span).get_volume()*debris.density
		dust += maxf(0,kg-kept)
	return result


func _recut_panel(hit: Dictionary,g: Dictionary,local: Vector3,ray: Vector3,energy: float,contact: bool) -> String:
	var result := _panel_damage(g.panel,local,g.body.global_basis.inverse()*ray,energy,g.kg,contact)
	if result.is_empty():
		return "Пролёт"
	if contact and result.action=="Удар":
		return result.action
	var pose: Transform3D = g.body.transform
	var velocity := Vector3.ZERO
	var spin := Vector3.ZERO
	if hit.kind=="active":
		velocity = g.body.linear_velocity
		spin = g.body.angular_velocity
		_watch.remove_at(hit.key)
		debris.active.remove_at(hit.key)
	else:
		_unload(g)
		debris.parked.remove_at(hit.key)
	pile.remove(g)
	g.body.free()
	var first := debris.active.size()
	for panel: FragmentPanel in result.panels:
		var parts := panel.parts()
		var away := pose.basis*(Cut.bounds(parts).get_center()-local)
		var kick := velocity
		if not contact:
			kick += (ray+0.7*away.normalized()+Vector3.UP*0.3)*minf(7.0,sqrt(energy*0.24/g.kg))
		_launch_panel(panel,parts,pose,kick,g.color)
		var piece: Dictionary = debris.active.back()
		piece.body.linear_velocity += spin.cross(piece.body.position-pose.origin)
		piece.body.angular_velocity = spin if contact else spin+ray.cross(away.normalized())*1.3
		if contact:
			piece.ready_tick = frames+5
		_monitor(piece)
	if result.panels.size()==2:
		clashes.separate(debris.active[first],debris.active[first+1],energy)
	if not contact:
		pile.wake(self)
		_reactions()
	return result.action


func _stroke() -> float:
	return profile.stroke


# A compound fragment wedged between static shapes may be pushed back
# and forth by penetration correction even with negligible velocity.
func _trapped(g: Dictionary) -> bool:
	var body: RigidBody3D = g.body
	# Many support shapes now share one StaticBody3D. Require a tighter
	# positional bound and a real upward contact for a single static body.
	var single: bool = g.touch==1 and g.has("panel")
	if debris.frames<240 or (g.touch<2 and not single) or body.linear_velocity.length_squared()>0.09:
		g.trapped = 0
		return false
	# Small chips can roll in place between two larger static surfaces.
	# Constrain the centre drift more strictly but allow their rotation.
	var chip: bool = g.kg<8 and Cut.bounds(g.parts).size.length()<0.4
	if not g.get("trapped",0):
		g.anchor_pose = body.transform
	var origin: Transform3D = g.anchor_pose
	if body.position.distance_to(origin.origin)>(0.06 if chip or single else 0.24) or (
			not chip and body.quaternion.angle_to(origin.basis.get_rotation_quaternion())>0.72):
		g.trapped = 0
		return false
	g.trapped += 1
	if g.trapped<(60 if chip else 120) or body.angular_velocity.length_squared()>0.25:
		return false
	if single:
		var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
		if state!=null:
			for i in state.get_contact_count():
				if state.get_contact_local_normal(i).y>0.7 and state.get_contact_collider_object(i) is StaticBody3D:
					return true
		return false
	var supports := 0
	for other in body.get_colliding_bodies():
		if other is StaticBody3D:
			supports += 1
	return supports>=2


func _deck_weight(key: int) -> float:
	return decks[key].get_meta("net_kg",deck_mass())


func balance() -> float:
	var missing := 0.0
	for key in decks:
		missing += deck_mass()-_deck_weight(key)
	return super.balance()+missing-dust


func _unload(group: Dictionary) -> void:
	var level: int = group.seat
	if level<0 or group.age<12 or not decks.has(level):
		return
	var weight := _shares(group.body.position.z)*float(group.kg)
	for ledger in [_parked,_standing]:
		if ledger.has(level):
			ledger[level] = (ledger[level]-weight).max(Vector2.ZERO)


func _wake_released(_level: int) -> void:
	pile.wake(self)


func busy() -> bool:
	return super.busy() or not clashes.queue.is_empty() or not pile.lost.is_empty()


func pile_stats() -> Dictionary:
	return {"bodies":pile.body_count(),"wakes":pile.wakes,"ground":clashes.landings,
		"backlog":clashes.backlog,"processed":clashes.processed,"max_batch":clashes.max_batch}


func _monitor(g: Dictionary) -> void:
	super._monitor(g)
	g.born_at = frames
	if secondary and clashes.enabled:
		clashes.snapshot(g,frames)
		g.body.body_shape_entered.connect(_shape_enter.bind(g))


func _shape_enter(_rid: RID,other: Node,index: int,_local_index: int,g: Dictionary) -> void:
	if other.has_meta("pile") and other.get_parent()==debris:
		clashes.observe(g.body,other,index)


func sample_box(id: String,size: Vector3,at: Vector3,parked: bool) -> void:
	var rho: float = Steel.Catalog.get_profile("steel").density*Steel.FILL if id=="steel" else Slab.RHO[int(id=="stone")]
	debris.launch_piece([AABB(-size/2,size)],Transform3D(Basis.IDENTITY,to_local(at)),Vector3.ZERO,
		Color(PROFILES[id].deck),null,false,id,rho)
	var g: Dictionary = debris.active.back()
	stock += g.kg
	g.body.angular_velocity = Vector3.ZERO
	if parked:
		g.seat = -1
		g.age = 0
		debris.park(debris.active.pop_back())
	else:
		_monitor(g)


func _enter(other: Node,g: Dictionary) -> void:
	super._enter(other,g)
	if secondary and clashes.enabled:
		if other.has_meta("fragment") and other.get_parent()==debris:
			clashes.observe(g.body,other)
		elif other.has_meta("ground") and clashes.ground_id!="off":
			clashes.observe(g.body,other)


func step(dt: float) -> void:
	pile.wake(self)
	clashes.resolve(self)
	super.step(dt)
	# A pile can form on the sample stand or outside a surviving house.
	if deck_losses>0 and not debris.active.is_empty():
		pile.rest.collect(self)
	if not debris.active.is_empty():
		if deck_losses==0 and clashes.pairs>0 and debris.frames>150:
			_compact()
		elif deck_losses>0 and debris.frames<=(60 if decks.is_empty() else 150) and frames>36:
			# Secondary fragments must not restart the rest timer of the entire pile.
			_compact(true)
	if secondary and clashes.enabled:
		for g in debris.active:
			clashes.snapshot(g,frames)


func _recut(hit: Dictionary,ray: Vector3,energy: float,contact := false) -> String:
	var active: bool = hit.kind=="active"
	var groups: Array = debris.active if active else debris.parked
	var g: Dictionary = groups[hit.key]
	var pose: Transform3D = g.body.transform
	var local: Vector3 = g.body.to_local(hit.at)
	if not contact:
		energy += clashes.take_work(g)
	if g.has("panel"):
		return _recut_panel(hit,g,local,ray,energy,contact)
	var box := Cut.bounds(g.parts)
	var pieces := [g.parts]
	var action := "Удар"
	var form: Bend = g.form
	var remaining := 0.0
	if g.material_id=="steel":
		var metal := Steel.Catalog.get_profile(g.material_id)
		# Local shell patch, capped for large panels. Small scraps shed
		# most of the impulse in free flight.
		var specific := energy*0.68/clampf(g.kg,100,200)
		if specific>metal.dent and box.size[box.size.max_axis_index()]>=0.15:
			var shape := Bend.new(box)
			if form!=null:
				local = form.rest_point(local)
				shape.copy_fold(form)
			form = shape
			var torn := form.bend(box,local,pose.basis.inverse()*ray,specific,metal)
			bends += 1
			action = "Изгиб стали"
			if torn:
				pieces = Cut.bisect(g.parts,local)
				action = "Разрыв стали"
	else:
		var mat := int(g.material_id=="stone")
		var limit: float = Slab.COST[mat]*minf(0.75,g.kg/Slab.RHO[mat])
		remaining = g.damage_j+energy
		action = "Трещина"
		if remaining>=limit:
			pieces = Cut.partition(g.parts,local,not contact and remaining>=5*limit,0.16 if mat else 0.09)
			remaining = 0
			action = "Крошка" if pieces.is_empty() else "Раскол обломка"
	if contact and action in ["Трещина","Удар"]:
		g.damage_j = remaining
		return action
	groups.remove_at(hit.key)
	var velocity := Vector3.ZERO
	var spin := Vector3.ZERO
	if active:
		velocity = g.body.linear_velocity
		spin = g.body.angular_velocity
		_watch.remove_at(hit.key)
	else:
		_unload(g)
	pile.remove(g)
	g.body.free()
	if pieces.is_empty():
		dust += g.kg
	else:
		if pieces.size()>1:
			debris.splits += 1
		var kick := minf(7.0,sqrt(energy*0.24/g.kg))
		var first_index := debris.active.size()
		for parts in pieces:
			var away: Vector3 = pose.basis*(Cut.bounds(parts).get_center()-local)
			var impulse := ray+away.normalized()*0.7+Vector3.UP*0.3
			if pieces.size()>1 and form==null:
				impulse = ray*0.55+away.normalized()*1.15+Vector3.UP*0.55
			# The solver already exchanged momentum for a body contact.
			var launch := velocity if contact else velocity+impulse*kick
			debris.launch_piece(parts,pose,launch,g.color,form,pieces.size()>1,g.material_id,g.rho)
			var piece: Dictionary = debris.active.back()
			piece.damage_j = remaining
			piece.body.linear_velocity += spin.cross(piece.body.position-pose.origin)
			piece.body.angular_velocity = spin if contact else spin+ray.cross(away.normalized())*1.3
			if contact:
				piece.ready_tick = frames+5
			_monitor(piece)
		if contact and pieces.size()==2:
			clashes.separate(debris.active[first_index],debris.active[first_index+1],energy)
	if not contact:
		pile.wake(self)
		_reactions()
	return action


func strike_visible(hit: Dictionary,ray: Vector3,energy: float) -> String:
	var key: int = hit.key
	match hit.kind:
		"wall":
			return "Стена" if impact(key,hit.point,energy) else "Пролёт"
		"active","parked":
			return _recut(hit,ray,energy)
		"end","deck":
			var is_deck: bool = hit.kind=="deck"
			var body: StaticBody3D = decks[key] if is_deck else ends[key].body
			var kg: float = _deck_weight(key) if is_deck else ends[key].kg
			var parts: Array = _deck_parts() if is_deck else ends[key].parts
			var panel: FragmentPanel
			if body.has_meta("panels"):
				panel = body.get_meta("panels")[0]
			else:
				panel = FragmentPanel.blank(material_id,parts)
			var result := _panel_damage(panel,body.to_local(hit.at),body.global_basis.inverse()*ray,energy,kg,false)
			if result.is_empty():
				return "Пролёт"
			var work: float = body.get_meta("damage_j",0.0)+energy
			body.set_meta("damage_j",work)
			var limit: float = kg*profile.strength*(36.0 if material_id=="steel" else 3.0)
			body.set_meta("panels",result.panels)
			# A shallow crater does not detach a supported slab. Keep only
			# its main connected web attached and release loose pieces now.
			if not result.slab.boxes.is_empty() and work<limit and not (result.lost and material_id=="steel"):
				var skin: FragmentPanel = result.panels[0]
				if result.lost:
					for extra: FragmentPanel in result.panels.slice(1):
						_queue(extra.parts(),body.transform,ray*1.5,Vector3(0,1,0))
						pending.back().append(extra)
					body.set_meta("panels",[skin])
					var net := 0.0
					for span in skin.spans:
						net += skin.box_at(span).get_volume()*debris.density
					if is_deck:
						body.set_meta("net_kg",net)
					else:
						ends[key].kg = net
					_reactions()
				skin.compile_piece([],Vector3.ZERO,deck_color if is_deck else end_color,false)
				for child in body.get_children():
					child.free()
				skin.attach(body)
				body.set_meta("fold",skin)
				pile.recheck(body,skin.shapes)
				pile.wake(self)
				return result.action
			if is_deck:
				_release_above(key,int(hit.at.z<global_position.z))
			else:
				_queue_panel(parts,body,ray*2.5,Vector3(0,0,1.0),end_color)
				body.free()
				ends.erase(key)
				_wake_released(0)
				_reactions()
			return result.action
	return "Пролёт"
