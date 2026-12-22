extends RefCounted
## Observe solver motion without changing velocities, contact geometry or
## the source panel. Each new fragment starts its own observation window.
const QUIET := 14
const JITTER := 36
const CAP := 12
var candidates := 0
var oscillations := 0
var retired := 0
var linked := 0
var largest := 0
var jitter_retired := 0


func _ready_to_rest(g: Dictionary,tower: Node3D) -> bool:
	var body: RigidBody3D = g.body
	if g.touch<=0 or g.has("job") or (tower.decks.has(g.seat) and g.age<12):
		g.rest_ticks = 0
		return false
	var velocity := body.linear_velocity
	var speed := velocity.length_squared()
	var spin := body.angular_velocity.length_squared()
	if speed>0.36 or spin>0.36:
		g.rest_ticks = 0
		return false
	if not g.get("rest_ticks",0):
		g.rest_pose = body.transform
		g.rest_ticks = 1
		g.rest_speed = velocity
		g.reversals = 0
		return false
	var start: Transform3D = g.rest_pose
	var drift := start.origin.distance_squared_to(body.position)
	var angle := body.quaternion.angle_to(start.basis.get_rotation_quaternion())
	if drift>0.035*0.035 or angle>0.10:
		g.rest_ticks = 0
		return false
	if velocity.dot(g.rest_speed)< -0.0001:
		g.reversals += 1
		oscillations += 1
	g.rest_speed = velocity
	g.rest_ticks += 1
	if g.rest_ticks<QUIET:
		return false
	# Distinguish a wobble from steady translation or rotation.
	var quiet := drift<0.012*0.012 and angle<0.035 and speed<0.01 and spin<0.04
	g.jitter = g.rest_ticks>=JITTER and g.reversals>=5 and speed<0.09 and spin<0.09
	return quiet or g.jitter


func collect(tower: Node3D) -> void:
	var active: Array = tower.debris.active
	var pile = tower.pile
	# Sample every tick, commit at four-tick boundaries to group neighbours
	# whose first contacts were a step or two apart.
	var pending := {}
	for i in range(active.size()-1,-1,-1):
		var g: Dictionary = active[i]
		if not _ready_to_rest(g,tower) or tower.frames%4!=0:
			continue
		candidates += 1
		pile._supports(g,false)
		pending[g.tag] = i
	if pending.is_empty():
		return
	# Compute the anchored closure before freeing ANY body. Pure cycles,
	# sliding piles and groups riding a moving carrier cannot root themselves.
	var selected := {}
	var changed := true
	while changed and selected.size()<CAP:
		changed = false
		for tag in pending:
			if selected.has(tag):
				continue
			var g: Dictionary = active[pending[tag]]
			var anchored: bool = not g.anchors.is_empty()
			for id in g.supports:
				if selected.has(id) or (pile.members.has(id) and pile._rooted(id)):
					anchored = true
					break
			if anchored:
				selected[tag] = true
				changed = true
				if selected.size()==CAP:
					break
	if selected.is_empty():
		return
	largest = maxi(largest,selected.size())
	# pending is in descending active index order. Keep _watch in lockstep.
	for tag in pending:
		if not selected.has(tag):
			continue
		var i: int = pending[tag]
		var g: Dictionary = active[i]
		for id in g.supports:
			if selected.has(id):
				linked += 1
				break
		if tower.decks.has(g.seat):
			var weight: Vector2 = tower._shares(g.body.position.z)*g.kg
			tower._parked[g.seat] = tower._parked.get(g.seat,Vector2.ZERO)+weight
		g.prepared = true
		jitter_retired += int(g.jitter)
		active.remove_at(i)
		tower._watch.remove_at(i)
		tower.debris.park(g)
		retired += 1
		tower.compacted += 1
	if active.is_empty():
		tower.debris.baked += 1
