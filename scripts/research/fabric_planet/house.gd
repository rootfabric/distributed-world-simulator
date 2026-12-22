extends Node3D
## One compiled load path per bearing. Only released parts enter the
## engine solver. Moving fragments become static compound shapes at rest.
const Plan = preload("res://scripts/research/fabric_planet/house_plan.gd")
const Section = preload("res://scripts/research/fabric_planet/falling_section.gd")
var clusters := {}
var taken := {}
var props := {}
var secondary := 0
var pierced := 0
var reactivated := 0
var braced_n := 0.0
var flight_ticks := 0
var crossed := {}
var column_for := {}
const SLEEP := 0
const FLIGHT := 1
const BREAK := 2
const FALL := 3
const DELAY := 5
const GAP := Vector3.ONE*0.006
var plan: Plan
var solids := {}
var shell: StaticBody3D
var pile: StaticBody3D
var floor_body: StaticBody3D
var hp := PackedByteArray()
var loads := PackedFloat64Array()
var supports := []
var barriers := []
var rubble_barriers := []
var weak := []
var pending := {}
var moving := []
var rest := {}
var phase := SLEEP
var revision := 0
var age := 0
var bakes := 0
var compactions := 0
var delay := 0
var quiet := 0
var reaction := 0.0
var loose_kg := 0.0
var shots := 0
var hits := 0
var direct := 0
var lost := 0
var crushed := 0
var decks := 0
var roofs := 0
var bodies := 0
var groups := 0
var ball := Vector3.ZERO
var velocity := Vector3.ZERO
var preset := 0
var last_hit := -1
var last_compile := 0
var peak := 0


func add_ground(width: float) -> void:
	floor_body = StaticBody3D.new()
	add_child(floor_body)
	_shape(floor_body,Transform3D(Basis.IDENTITY,Vector3.DOWN*0.15),Vector3(width,0.3,width))


func setup(drawing: Plan, own_ground := true) -> void:
	plan = drawing
	if own_ground:
		add_ground(256.0)
	for column in plan.columns.values():
		for id in column:
			column_for[id] = column
	hp.resize(plan.count)
	loads.resize(plan.count)
	supports.resize(plan.count)
	reset()


func reset() -> void:
	for group in moving:
		group.body.free()
	moving.clear()
	clusters.clear()
	taken.clear()
	props.clear()
	secondary = 0
	pierced = 0
	reactivated = 0
	flight_ticks = 0
	crossed.clear()
	if pile!=null:
		pile.free()
	pile = StaticBody3D.new()
	pile.set_meta("rubble",true)
	add_child(pile)
	hp.fill(100)
	rest.clear()
	rubble_barriers.clear()
	loose_kg = 0
	age = 0
	hits = 0
	shots = 0
	direct = 0
	lost = 0
	crushed = 0
	decks = 0
	roofs = 0
	bodies = 0
	groups = 0
	peak = 0
	quiet = 0
	last_hit = -1
	preset = 0
	ball = Vector3.ZERO
	velocity = Vector3.ZERO
	revision += 1
	_compile()


func _shape(parent: CollisionObject3D, at: Transform3D, dims: Vector3) -> CollisionShape3D:
	var node := CollisionShape3D.new()
	node.shape = plan.box(dims)
	node.transform = at
	parent.add_child(node)
	return node


func _obstacle(list: Array, at: Transform3D, dims: Vector3) -> void:
	var box := at*AABB(-dims*0.5,dims)
	if box.position.y<1.88 and box.end.y>0.23:
		list.append(Rect2(Plan.ORIGIN+Vector2(box.position.x,box.position.z),
			Vector2(box.size.x,box.size.z)).grow(0.26))


func _fixed(id: int, at: Transform3D, dims: Vector3) -> void:
	if solids.has(id):
		var shape: CollisionShape3D = solids[id]
		if shape.transform!=at or shape.shape.size!=dims-GAP:
			shape.transform = at
			shape.shape = plan.box(dims-GAP)
	else:
		solids[id] = _shape(shell,at,dims-GAP)
		solids[id].set_meta("part",id)
	_obstacle(barriers,at,dims)


# Fold contiguous bricks of each pier into a single vertical collider.
func _colliders() -> void:
	if shell==null:
		shell = StaticBody3D.new()
		add_child(shell)
	# Remove only obsolete component colliders. Intact piers stay in the
	# broad phase. A rebuilt pier can start below an old fragment.
	for id in solids.keys():
		if not hp[id] or (shots==0 and plan.kind[id]==Plan.BRICK):
			solids[id].free()
			solids.erase(id)
	barriers = rubble_barriers.duplicate()
	for column in plan.columns.values():
		var first := -1
		var last := -1
		for id in column:
			if hp[id]==0:
				continue
			if last>=0 and plan.pose[id].origin.y-plan.pose[last].origin.y>Plan.H*1.1:
				_segment(first,last)
				first = -1
			if first<0:
				first = id
			last = id
		if first>=0:
			_segment(first,last)
	for i in plan.count:
		if hp[i] and plan.kind[i]!=Plan.BRICK:
			_fixed(i,plan.pose[i],plan.size[i])


func _segment(first: int, last: int) -> void:
	var a := plan.pose[first].origin
	var b := plan.pose[last].origin
	_fixed(first,Transform3D(Basis.IDENTITY,(a+b)*0.5),plan.size[first]+(b-a))


func _remove(id: int, impulse: Vector3, reason: String) -> void:
	hp[id] = 0
	loose_kg += plan.kg[id]
	pending[id] = {"kick":impulse,"reason":reason}
	if not clusters.is_empty():
		_wake_above(plan.pose[id]*AABB(-plan.size[id]*0.5,plan.size[id]))
	match reason:
		"hit": direct += 1
		"load": crushed += 1
		"support": lost += 1
	if plan.kind[id]==Plan.DECK:
		decks += 1
	if plan.kind[id]==Plan.ROOF:
		roofs += 1


func _compile() -> void:
	var start := Time.get_ticks_usec()
	bakes += 1
	reaction = 0.0
	braced_n = 0
	weak.clear()
	# A falling support can wake a prop used earlier in the pass. Every
	# retry removes at least one resting body, so the loop is bounded.
	while not _assign_seats():
		pass
	for i in range(plan.count-1,-1,-1):
		if not hp[i]:
			continue
		if loads[i]>plan.limit[i]*(0.4+0.006*hp[i]):
			weak.append(i)
		if supports[i].is_empty():
			reaction += loads[i]
		else:
			for seat in supports[i]:
				for lower in seat:
					var force: float = loads[i]/(supports[i].size()*seat.size())
					if lower<0:
						reaction += force
						braced_n += force
					else:
						loads[lower] += force
	delay = DELAY if not weak.is_empty() else 0
	_colliders()
	_release()
	last_compile = Time.get_ticks_usec()-start


func _assign_seats() -> bool:
	props.clear()
	loads.fill(0)
	for i in plan.count:
		supports[i] = []
		if not hp[i]:
			continue
		for seat in plan.seats[i]:
			var live := []
			for lower in seat:
				if hp[lower]:
					live.append(lower)
			if live.is_empty() and not rest.is_empty():
				var prop := _support(i,seat)
				if prop>=0:
					live.append(-prop-1)
					props[prop] = true
			if live.is_empty():
				_remove(i,Vector3.ZERO,"support")
				break
			supports[i].append(live)
		if hp[i]:
			loads[i] = plan.kg[i]*Plan.G
	for id in props:
		if not rest.has(id):
			return false
	return true


# Bricks still bonded above a broken joint drop as one rigid section.
# Direct hits, lintels, slab strips and pitched panels separate individually.
func _release() -> void:
	for column in plan.columns.values():
		var ids := []
		var previous := -1
		for id in column:
			if not pending.has(id) or pending[id].reason!="support":
				continue
			if previous>=0 and plan.pose[id].origin.y-plan.pose[previous].origin.y>1.1*Plan.H:
				_spawn(ids)
				ids = []
			ids.append(id)
			previous = id
		if not ids.is_empty():
			_spawn(ids)
	for id in pending.keys():
		_spawn([id])
	peak = maxi(peak,moving.size())


func _spawn(ids: Array, loose_pose = null, kick := Vector3.ZERO) -> void:
	quiet = 0
	var first: int = ids.front()
	var dims := plan.size[first]
	dims.y += (ids.size()-1)*Plan.H
	var at := plan.pose[first]
	at.origin.y += (ids.size()-1)*Plan.H*0.5
	if loose_pose!=null:
		at = loose_pose
	var body := Section.new()
	# A brick can travel more than its own thickness per tick in a shaft.
	body.continuous_cd = floor_body == null
	if plan.kg[first]*ids.size()>=20:
		body.max_contacts_reported = 12
	body.transform = at
	body.mass = plan.kg[first]*ids.size()
	# The planet project has zero global gravity. Apply gravity locally.
	body.gravity_scale = 0
	body.constant_force = Vector3.DOWN*body.mass*Plan.G
	body.linear_damp = 0.55
	body.angular_damp = 1.9
	body.linear_velocity = pending[first].kick if loose_pose==null else kick
	if ids.size()>1:
		groups += 1
	body.angular_velocity = Vector3(0.34 if first%2 else -0.34,0,0.14)
	_shape(body,Transform3D.IDENTITY,dims-GAP)
	add_child(body)
	var local := []
	for id in ids:
		local.append(at.affine_inverse()*plan.pose[id] if loose_pose==null else Transform3D.IDENTITY)
		pending.erase(id)
	moving.append({"body":body,"ids":ids,"local":local,"dims":dims})
	bodies += 1


func _compact() -> void:
	var old := rubble_barriers.size()
	for group in moving:
		var at: Transform3D = group.body.transform
		var shape := _shape(pile,at,group.dims-GAP)
		shape.set_meta("cluster",group.ids[0])
		var cluster := {"shape":shape,"ids":group.ids,"at":at,"dims":group.dims}
		_obstacle(rubble_barriers,at,group.dims)
		for j in group.ids.size():
			rest[group.ids[j]] = at*group.local[j]
			clusters[group.ids[j]] = cluster
		group.body.free()
	moving.clear()
	barriers.append_array(rubble_barriers.slice(old))
	compactions += 1


func fire(from: Vector3, target: int, kind: int) -> bool:
	if phase==FLIGHT or target<0 or target>=plan.count or taken.has(target) or kind not in [0,1,2]:
		return false
	if not from.is_finite() or from.length()>10.0:
		return false
	var aim: Transform3D = plan.pose[target] if hp[target] else debris()[target]
	var delta := aim.origin-from
	var dt := Vector2(delta.x,delta.z).length()/Plan.SPEED
	dt = maxf(dt,maxf(0.12,absf(delta.y)/10.0))
	velocity = delta/dt+Vector3.UP*Plan.G*dt*0.5
	if velocity.length()>18.0:
		return false
	flight_ticks = 0
	crossed.clear()
	shots += 1
	phase = FLIGHT
	revision += 1
	age = 0
	ball = from
	preset = kind
	last_hit = -1
	quiet = 0
	return true


func _impact(id: int) -> void:
	_impact_round(id,Plan.MASS[preset],Plan.RADII[preset]+0.11)


func _impact_round(id: int, mass: float, radius: float) -> void:
	# Count successful shots, even if one ball reaches several targets.
	if last_hit<0:
		hits += 1
	last_hit = id
	if not hp[id]:
		var transfer := mass/(mass+plan.kg[id])
		_scatter(id,(velocity*transfer).limit_length(6.0))
		crossed[id] = true
		# The ball can push past lighter, unbonded parts. Spend additional
		# energy on deformation and limit work inside a dense pile.
		velocity *= transfer*0.9
		if mass<=plan.kg[id] or velocity.length()<3.0 or crossed.size()>=4:
			phase = BREAK
		return
	phase = BREAK
	var weights := {}
	var total := 0.0
	for i in plan.count:
		if not hp[i]:
			continue
		var d2 := plan.pose[id].origin.distance_squared_to(plan.pose[i].origin)
		if d2>9*radius*radius:
			continue
		var w := exp(-0.5*d2/(radius*radius))
		total += w
		weights[i] = w
	var energy: float = 0.5*mass*velocity.length_squared()
	for i in weights:
		var share: float = energy*weights[i]/total
		var cost: float = [68,570,1400,320,105][plan.kind[i]]
		var damage := floori(share*80/cost)
		if damage<hp[i]:
			hp[i] -= damage
		else:
			var v := (velocity.normalized()+0.85*(plan.pose[i].origin-plan.pose[id].origin)).normalized()
			_remove(i,v*minf(4.0,sqrt(0.3*share/plan.kg[i])),"hit")
	_compile()


func _fly() -> void:
	flight_ticks += 1
	var remaining := Plan.DT
	while remaining>0.000001 and phase==FLIGHT:
		var next := ball+velocity*remaining+Vector3.DOWN*Plan.G*remaining*remaining*0.5
		var loose := debris()
		for id in crossed:
			loose.erase(id)
		var contact := plan.intersect(ball,next,hp,Plan.RADII[preset],loose)
		if contact.x<0:
			ball = next
			velocity.y -= Plan.G*remaining
			break
		ball = ball.lerp(next,contact.y)
		velocity.y -= Plan.G*remaining*contact.y
		remaining *= 1.0-contact.y
		_impact(int(contact.x))
	if phase==FLIGHT and (ball.y<0 or flight_ticks>=60):
		phase = FALL


func tick() -> bool:
	if phase==SLEEP:
		return false
	age += 1
	_contacts()
	if delay>0:
		delay -= 1
		if delay==0:
			for i in weak:
				_remove(i,Vector3.ZERO,"load")
			_compile()
	if phase==FLIGHT:
		_fly()
		return true
	phase = BREAK if delay>0 else FALL
	# Compare displacement over a full quiet window. Instantaneous contact
	# velocities oscillate under a heavy slab even for a resting brick.
	var frame := Engine.get_physics_frames()
	if quiet==0:
		quiet = frame
		for group in moving:
			group.anchor = group.body.transform
	for group in moving:
		var body: RigidBody3D = group.body
		if age>72 and body.linear_damp<1.0 and body.linear_velocity.length()<0.65:
			body.linear_damp = 15.0
			body.angular_damp = 32.0
		var anchor: Transform3D = group.anchor
		var turn := anchor.basis.get_rotation_quaternion().angle_to(body.quaternion)
		var drift := body.position.distance_to(anchor.origin)
		# A narrow brick jammed under a floor can rock about its long axis.
		# Limit its centre and angular excursion separately for 0.6 seconds.
		var tolerance := 0.065 if age>72 else 0.025
		if drift>0.022 or turn>0.16 or turn*0.5*group.dims.length()>tolerance:
			quiet = 0
	if delay==0 and (moving.is_empty() or (quiet>0 and frame-quiet>=36)):
		if not moving.is_empty():
			_compact()
		revision += 1
		phase = SLEEP
	return true


func balanced() -> bool:
	return absf(reaction-(plan.total-loose_kg)*Plan.G)<0.001


func debris() -> Dictionary:
	var all := rest.duplicate()
	for group in moving:
		for j in group.ids.size():
			all[group.ids[j]] = group.body.transform*group.local[j]
	return all


func snapshot() -> Dictionary:
	var all := debris()
	var poses := PackedVector3Array()
	poses.resize(all.size()*2)
	var removed := PackedInt32Array(taken.keys())
	var n := 0
	for i in plan.count:
		if not hp[i] and not taken.has(i):
			var at: Transform3D = all[i]
			poses[n] = at.origin
			poses[n+1] = at.basis.get_euler()
			n += 2
	return {"taken":removed,"pierced":pierced,"secondary":secondary,"wake":reactivated,"props":props.size(),
		"hp":hp.duplicate(),"poses":poses,"ball":ball if phase==FLIGHT else Vector3.ZERO,
		"phase":phase,"revision":revision,"age":age,"shots":shots,"hits":hits,"preset":preset,
		"decks":decks,"roofs":roofs,"direct":direct,"lost":lost,"crushed":crushed,
		"bodies":pile.get_child_count()+moving.size(),"moving":moving.size(),"bakes":bakes,"packed":compactions}

# Probe the missing bearing with a short vertical segment against the actual
# resting oriented boxes. A pile transfers its reaction directly to ground.
func _support(id: int, seat: Array) -> int:
	var base := plan.pose[id].origin.y-plan.size[id].y*0.5
	for lower in seat:
		var p := plan.pose[lower].origin
		p.y = base
		if plan.kind[id]==Plan.BRICK:
			p = Vector3(plan.pose[id].origin.x,base,plan.pose[id].origin.z)
		for part in rest:
			var at: Transform3D = rest[part]
			var half := plan.size[part]*0.5
			var inv := at.affine_inverse()
			var q = AABB(-half,plan.size[part]).intersects_segment(
				inv*(p+Vector3.UP*0.025),inv*(p-Vector3.UP*0.04))
			if q!=null:
				return part
	return -1


func _contacts() -> void:
	var changed := false
	var wake := {}
	for g in moving:
		for event in g.body.contacts:
			var id: int = event[0]
			if id==-1:
				if event.size()>3 and clusters.has(event[3]):
					wake[event[3]] = true
				# A dropped slab can strike the floor through a short layer
				# of debris. Attenuate the vertical shock, never cross a storey.
				if not plan.village:
					continue
				var point := to_local(event[2])
				var down := point-Vector3.UP*1.2
				for slab in plan.middle:
					if hp[slab] and AABB(plan.pose[slab].origin-plan.size[slab]*0.5,
							plan.size[slab]).intersects_segment(point,down)!=null:
						id = slab
						event[1] *= 0.70
						break
				if id<0:
					continue
			if not hp[id]:
				continue
			if column_for.has(id):
				var y: float = to_local(event[2]).y
				for i in column_for[id]:
					if hp[i] and absf(plan.pose[i].origin.y-y)<Plan.H*0.55:
						id = i
						break
			var cost: float = [340,850,520,380,170][plan.kind[id]]
			var damage := floori(100.0*event[1]/cost)
			if damage>=hp[id]:
				_remove(id,Vector3.DOWN*0.4,"hit")
				secondary += 1
				if id in plan.middle and plan.kind[g.ids[0]]==Plan.DECK:
					pierced += 1
				changed = true
			elif damage>0:
				hp[id] -= damage
				changed = true
		g.body.contacts.clear()
	for id in wake:
		if clusters.has(id):
			var group: Dictionary = clusters[id]
			_unpack(group,-1,Vector3.ZERO,false)
			_wake_above(group.at*AABB(-group.dims*0.5,group.dims),true)
			changed = true
	if changed:
		_compile()


func _unpack(cluster: Dictionary, target: int, kick: Vector3, salvage: bool) -> void:
	cluster.shape.free()
	for id in cluster.ids:
		var at: Transform3D = rest[id]
		rest.erase(id)
		clusters.erase(id)
		if salvage and id==target:
			taken[id] = true
		else:
			_spawn([id],at,kick if id==target else Vector3.ZERO)
			reactivated += 1


func _wake_above(hitbox: AABB, changed := false) -> void:
	var next := [hitbox]
	while not next.is_empty():
		var box: AABB = next.pop_back()
		for id in clusters.keys():
			if not clusters.has(id):
				continue
			var other: Dictionary = clusters[id]
			if id!=other.ids[0]:
				continue
			var bounds: AABB = other.at*AABB(-other.dims*0.5,other.dims)
			if bounds.end.y>box.end.y and bounds.intersects(box.grow(0.035)):
				next.append(bounds)
				_unpack(other,-1,Vector3.ZERO,false)
				changed = true
	if changed:
		rubble_barriers.clear()
		for id in clusters:
			var c: Dictionary = clusters[id]
			if id==c.ids[0]:
				_obstacle(rubble_barriers,c.at,c.dims)


func _scatter(target: int, kick: Vector3, salvage := false) -> void:
	if clusters.has(target):
		var group: Dictionary = clusters[target]
		var hitbox: AABB = group.at*AABB(-group.dims*0.5,group.dims)
		_unpack(group,target,kick,salvage)
		_wake_above(hitbox,true)
		_compile()
	else:
		for group in moving:
			if target not in group.ids:
				continue
			var body: RigidBody3D = group.body
			if group.ids.size()==1:
				body.sleeping = false
				body.linear_velocity += kick
				body.linear_damp = 0.55
				body.angular_damp = 1.9
				reactivated += 1
				return
			moving.erase(group)
			for j in group.ids.size():
				var id: int = group.ids[j]
				_spawn([id],body.transform*group.local[j],body.linear_velocity+(kick if id==target else Vector3.ZERO))
				reactivated += 1
			body.free()
			return


func recover(id: int, hand: Vector3) -> bool:
	if phase==FLIGHT or not rest.has(id) or not hand.is_finite():
		return false
	if hand.distance_to(rest[id].origin)>3.5:
		return false
	_scatter(id,Vector3.ZERO,true)
	revision += 1
	phase = FALL
	return true
