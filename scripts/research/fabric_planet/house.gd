extends Node3D
## One compiled load path per bearing. Only released parts enter the
## engine solver. Moving fragments become static compound shapes at rest.
const Plan = preload("res://scripts/research/fabric_planet/house_plan.gd")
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
	hp.resize(plan.count)
	loads.resize(plan.count)
	supports.resize(plan.count)
	reset()


func reset() -> void:
	if phase!=SLEEP:
		return
	if pile!=null:
		pile.free()
	pile = StaticBody3D.new()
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
	loads.fill(0)
	weak.clear()
	for i in plan.count:
		supports[i] = []
		if not hp[i]:
			continue
		for seat in plan.seats[i]:
			var live := []
			for lower in seat:
				if hp[lower]:
					live.append(lower)
			if live.is_empty():
				_remove(i,Vector3.ZERO,"support")
				break
			supports[i].append(live)
		if hp[i]:
			loads[i] = plan.kg[i]*Plan.G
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
					loads[lower] += loads[i]/(supports[i].size()*seat.size())
	delay = DELAY if not weak.is_empty() else 0
	_colliders()
	_release()
	last_compile = Time.get_ticks_usec()-start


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


func _spawn(ids: Array) -> void:
	quiet = 0
	var first: int = ids.front()
	var dims := plan.size[first]
	dims.y += (ids.size()-1)*Plan.H
	var at := plan.pose[first]
	at.origin.y += (ids.size()-1)*Plan.H*0.5
	var body := RigidBody3D.new()
	body.transform = at
	body.mass = plan.kg[first]*ids.size()
	# The planet project has zero global gravity. Apply gravity locally.
	body.gravity_scale = 0
	body.constant_force = Vector3.DOWN*body.mass*Plan.G
	body.linear_damp = 0.55
	body.angular_damp = 1.9
	body.linear_velocity = pending[first].kick
	if ids.size()>1:
		groups += 1
	body.angular_velocity = Vector3(0.34 if first%2 else -0.34,0,0.14)
	_shape(body,Transform3D.IDENTITY,dims-GAP)
	add_child(body)
	var local := []
	for id in ids:
		local.append(at.affine_inverse()*plan.pose[id])
		pending.erase(id)
	moving.append({"body":body,"ids":ids,"local":local,"dims":dims})
	bodies += 1


func _compact() -> void:
	var old := rubble_barriers.size()
	for group in moving:
		var at: Transform3D = group.body.transform
		_shape(pile,at,group.dims-GAP)
		_obstacle(rubble_barriers,at,group.dims)
		for j in group.ids.size():
			rest[group.ids[j]] = at*group.local[j]
		group.body.free()
	moving.clear()
	barriers.append_array(rubble_barriers.slice(old))
	compactions += 1


func fire(from: Vector3, target: int, kind: int) -> bool:
	if phase!=SLEEP or target<0 or target>=plan.count or hp[target]==0 or kind not in [0,1,2]:
		return false
	if not from.is_finite() or from.length()>10.0:
		return false
	var delta := plan.pose[target].origin-from
	var dt := Vector2(delta.x,delta.z).length()/Plan.SPEED
	if dt<0.065:
		return false
	velocity = delta/dt+Vector3.UP*Plan.G*dt*0.5
	if velocity.length()>18.0:
		return false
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
	hits += 1
	last_hit = id
	var radius: float = Plan.RADII[preset]+0.11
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
	var energy: float = 0.5*Plan.MASS[preset]*velocity.length_squared()
	for i in weights:
		var share: float = energy*weights[i]/total
		var cost: float = [68,570,1400,320][plan.kind[i]]
		var damage := floori(share*80/cost)
		if damage<hp[i]:
			hp[i] -= damage
		else:
			var v := (velocity.normalized()+0.85*(plan.pose[i].origin-plan.pose[id].origin)).normalized()
			_remove(i,v*minf(4.0,sqrt(0.3*share/plan.kg[i])),"hit")
	_compile()


func _fly() -> void:
	var next := ball+velocity*Plan.DT+Vector3.DOWN*Plan.G*Plan.DT*Plan.DT*0.5
	var contact := plan.intersect(ball,next,hp,Plan.RADII[preset])
	if contact.x>=0:
		ball = ball.lerp(next,contact.y)
		velocity.y -= Plan.G*Plan.DT*contact.y
		_impact(int(contact.x))
		phase = BREAK
	else:
		ball = next
		velocity.y -= Plan.G*Plan.DT
		if ball.y<0 or age>60:
			phase = SLEEP
			revision += 1


func tick() -> bool:
	if phase==SLEEP:
		return false
	age += 1
	if phase==FLIGHT:
		_fly()
		return true
	if delay>0:
		delay -= 1
		if delay==0:
			for i in weak:
				_remove(i,Vector3.ZERO,"load")
			_compile()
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


func snapshot() -> Dictionary:
	var poses := PackedVector3Array()
	poses.resize((direct+lost+crushed)*2)
	var all := rest.duplicate()
	for group in moving:
		for j in group.ids.size():
			all[group.ids[j]] = group.body.transform*group.local[j]
	var n := 0
	for i in plan.count:
		if not hp[i]:
			var at: Transform3D = all[i]
			poses[n] = at.origin
			poses[n+1] = at.basis.get_euler()
			n += 2
	return {"hp":hp.duplicate(),"poses":poses,"ball":ball if phase==FLIGHT else Vector3.ZERO,
		"phase":phase,"revision":revision,"age":age,"shots":shots,"hits":hits,"preset":preset,
		"decks":decks,"roofs":roofs,"direct":direct,"lost":lost,"crushed":crushed,
		"bodies":bodies,"moving":moving.size(),"bakes":bakes,"packed":compactions}
