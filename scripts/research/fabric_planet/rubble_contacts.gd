extends RefCounted
## New contact pairs only. Observe during the solver callback and apply
## irreversible changes at the next safe fixed step, before M9 settlement.
const MIN_CLOSING := 4.0
const MIN_WORK := 3000.0
const ABSORBED := 0.24
const COMPLIANCE := {"stone":0.85,"concrete":1.0,"steel":1.25}
var enabled := true
var pairs := 0
var splits := 0
var folds := 0
const Pile = preload("rubble_pile.gd")
const GROUND := {"off":0.0,"sand":0.012,"soil":0.055,"rock":0.24}
const BUDGET := 4
var ground_id := "soil"
var landings := 0
var queue := []
var backlog := 0
var processed := 0
var max_batch := 0
var delayed_panels := 0
var max_panels := 0
var pending := {}
var last := {}

# One soft time budget shared by all lanes. Finish an atomic fracture
# even if it overruns. Rotate the first deferred lane to the front next tick.
class StepBudget:
	var limit_us := 14000
	var spent_us := 0
	var panel_used := false
	var deferred := 0
	var overrun_steps := 0
	var max_us := 0
	var first: Node3D

	func begin() -> void:
		spent_us = 0
		panel_used = false
		first = null

	func allow(tower: Node3D,unserved: bool) -> bool:
		# A detailed panel reserves the remainder of this step. This
		# keeps lane order independent of CPU speed in the tower range.
		if not panel_used and (spent_us<limit_us or spent_us==0):
			return true
		if unserved and first==null:
			first = tower
		deferred += 1
		return false

	func charge(us: int,panel: bool) -> void:
		if spent_us<=limit_us and spent_us+us>limit_us:
			overrun_steps += 1
		panel_used = panel_used or panel
		spent_us += us
		max_us = maxi(max_us,spent_us)


var budget: StepBudget



func observe(a: RigidBody3D,b: PhysicsBody3D,index := -1) -> void:
	var target: Node3D = b
	if index>=0:
		var g := Pile.member(b,index)
		if g.is_empty():
			return
		target = g.body
	var x := a.get_instance_id()
	var y := target.get_instance_id()
	var key := [mini(x,y),maxi(x,y)]
	if not pending.has(key):
		pending[key] = [a,b,target]


func snapshot(g: Dictionary,tick: int) -> void:
	var body: RigidBody3D = g.body
	g.incoming = body.linear_velocity
	g.rotation_rate = body.angular_velocity
	g.budget = 0.5*g.kg*g.incoming.length_squared()
	g.ready_tick = g.get("ready_tick",tick)


func _velocity(body: Node3D,g: Dictionary,point: Vector3) -> Vector3:
	if not body is RigidBody3D:
		return Vector3.ZERO
	return g.incoming+g.rotation_rate.cross(point-body.global_position)


func _add(body: Node3D,point: Vector3,normal: Vector3,work: float) -> void:
	var g: Dictionary = body.get_meta("fragment")
	if not g.has("job"):
		g.job = {"work":0.0,"largest":0.0,"body":body}
		queue.append(g.job)
	var hit: Dictionary = g.job
	hit.work += work
	if work>hit.largest:
		hit.largest = work
		hit.local = body.to_local(point)
		hit.normal = body.global_basis.inverse()*normal


func take_work(g: Dictionary) -> float:
	if not g.has("job"):
		return 0.0
	var work: float = g.job.work
	g.job.body = null
	g.erase("job")
	return work


func _pair(a: RigidBody3D,collider: PhysicsBody3D,b: Node3D,tick: int) -> void:
	var first: Dictionary = a.get_meta("fragment")
	var ground := collider.has_meta("ground")
	var second: Dictionary = {} if ground else b.get_meta("fragment")
	if tick<first.get("ready_tick",0) or tick<second.get("ready_tick",0):
		return
	var state := PhysicsServer3D.body_get_direct_state(a.get_rid())
	if state==null or not first.has("incoming") or (b is RigidBody3D and not second.has("incoming")):
		return
	var point := Vector3.ZERO
	var normal := Vector3.ZERO
	var n := 0
	for k in state.get_contact_count():
		if state.get_contact_collider(k)!=collider.get_rid():
			continue
		if collider!=b and Pile.member(collider,state.get_contact_collider_shape(k)).get("body")!=b:
			continue
		var axis := state.get_contact_local_normal(k)
		if n and normal.dot(axis)<0.9:
			continue
		normal = axis
		point += state.get_contact_local_position(k)
		n += 1
	if n==0:
		return
	point /= n
	var closing := (_velocity(b,second,point)-_velocity(a,first,point)).dot(normal)
	if closing<MIN_CLOSING:
		return
	if ground:
		var energy := minf(0.5*first.kg*closing*closing,first.budget)
		var work: float = energy*GROUND[ground_id]
		if work>=MIN_WORK:
			first.budget -= energy
			landings += 1
			_add(a,point,normal,work)
		return
	var reduced: float = first.kg*second.kg/(first.kg+second.kg)
	var other_budget: float = second.budget if b is RigidBody3D else 0.0
	var available: float = first.budget+other_budget
	var energy := minf(0.5*reduced*closing*closing,available)
	var work := energy*ABSORBED
	if work<MIN_WORK:
		return
	# A single falling plate may touch several neighbours on this tick.
	var left := 1.0-energy/available
	first.budget *= left
	if b is RigidBody3D:
		second.budget *= left
	var compliance: float = COMPLIANCE[first.material_id]
	var share: float = compliance/(compliance+COMPLIANCE[second.material_id])
	_add(a,point,normal,work*share)
	_add(b,point,-normal,work*(1.0-share))
	pairs += 1
	last = {"tick":tick,"speed":closing,"energy":energy,"work":work,"point":point,
		"a":first.material_id,"b":second.material_id,"moving_pair":b is RigidBody3D}


# Opposite impulses conserve the parent momentum. Reserve up to 8% of
# the absorbed work for opening the crack, with a relative speed cap.
func separate(a: Dictionary,b: Dictionary,work: float) -> void:
	var delta: Vector3 = b.body.position-a.body.position
	var reduced: float = a.kg*b.kg/(a.kg+b.kg)
	var impulse := delta.normalized()*minf(2.5*reduced,sqrt(2.0*reduced*work*0.08))
	a.body.linear_velocity -= impulse/a.kg
	b.body.linear_velocity += impulse/b.kg


func resolve(tower: Node3D) -> void:
	if pending.is_empty() and queue.is_empty():
		return
	if enabled and tower.secondary:
		for pair in pending.values():
			if is_instance_valid(pair[0]) and is_instance_valid(pair[1]) and is_instance_valid(pair[2]):
				_pair(pair[0],pair[1],pair[2],tower.frames)
	pending.clear()
	backlog = maxi(backlog,queue.size())
	var changed := false
	var count := 0
	var panels := 0
	while count<BUDGET and not queue.is_empty():
		var hit: Dictionary = queue.front()
		var body: Node3D = hit.body
		if not is_instance_valid(body):
			queue.pop_front()
			continue
		var g: Dictionary = body.get_meta("fragment")
		# A compound panel can publish up to eight detailed patches.
		# Preserve FIFO and the local contact until its turn comes. Manual
		# impacts can still consume queued work without waiting for the pile.
		if g.has("panel") and panels>=1:
			delayed_panels += 1
			break
		if budget!=null and not budget.allow(tower,count==0):
			break
		panels += int(g.has("panel"))
		queue.pop_front()
		g.erase("job")
		var active := body is RigidBody3D
		var groups: Array = tower.debris.active if active else tower.debris.parked
		hit.key = groups.find(g)
		hit.kind = "active" if active else "parked"
		hit.at = body.to_global(hit.local)
		var before: int = tower.debris.splits
		var bends: int = tower.bends
		var start := Time.get_ticks_usec()
		tower._recut(hit,body.global_basis*hit.normal,hit.work,true)
		if budget!=null:
			budget.charge(Time.get_ticks_usec()-start,g.has("panel"))
		splits += tower.debris.splits-before
		folds += tower.bends-bends
		changed = changed or not is_instance_valid(body)
		count += 1
	processed += count
	max_batch = maxi(max_batch,count)
	max_panels = maxi(max_panels,panels)
	if changed:
		tower.pile.wake(tower)
		tower._reactions()
