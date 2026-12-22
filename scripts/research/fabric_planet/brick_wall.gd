extends RefCounted
## FABRIC impact fixture. A single bonded leaf, running bond, vertical dead
## load. The support graph is acyclic: at most one bedless brick can bridge
## sideways to a directly supported neighbour before descending a course.
const Physics = preload("res://scripts/research/fabric_planet/depot_model.gd")
const COLS := 20
const ROWS := 16
const COUNT := COLS*ROWS
const SIZE := Vector3(0.24,0.13,0.14)
const ORIGIN := Vector2(-7,-5)
const BASE := 0.105
const KG := 2.5
const DT := 1.0/30.0
const ACCEL := Vector3.DOWN*Physics.G
const MASS := [3.0,10.0,24.0]
const RADIUS := [0.075,0.11,0.145]
const SPEED := 8.0
const CRUSH_N := 1050.0
const SHEAR_N := 280.0
const FRACTURE_J := 22.0
const DELAY := 6
const SLEEP := 0
const SHOT := 1
const BREAK := 2
const SETTLE := 3

var width: int
var count: int
var hp := PackedByteArray()
var centers := PackedVector3Array()
var below := []
var reactions := PackedFloat64Array()
var paths := []
var weak := PackedInt32Array()
var barriers := []
var rubble := {}
var moving := {}
var phase := SLEEP
var shot := Vector3.ZERO
var velocity := Vector3.ZERO
var preset := 0
var revision := 0
var age := 0
var impacts := 0
var misses := 0
var direct := 0
var unsupported := 0
var overloaded := 0
var reaction := 0.0
var delay := 0
var bakes := 0
var last_bake_us := 0
var total_bake_us := 0
var last_hit := -1
var last_energy := 0.0


static func center(i: int, columns := COLS) -> Vector3:
	var y := floori(float(i)/columns)
	return Vector3((i%columns - (columns-1)*0.5 + (0.25 if y%2 else -0.25))*SIZE.x,
		(y+0.5)*SIZE.y,0)


func _init(columns := COLS) -> void:
	width = columns
	count = width*ROWS
	centers.resize(count)
	for i in count:
		centers[i] = center(i,width)
		var contacts := PackedInt32Array()
		if i >= width:
			contacts.append(i-width)
			var j := 1 if floori(float(i)/width)%2 else -1
			if i%width+j >= 0 and i%width+j < width:
				contacts.append(i-width+j)
		below.append(contacts)
		paths.append(PackedInt32Array())
	hp.resize(count)
	reactions.resize(count)
	reset()


func reset() -> void:
	hp.fill(100)
	age = 0
	shot = Vector3.ZERO
	velocity = Vector3.ZERO
	preset = 0
	moving.clear()
	rubble.clear()
	direct = 0
	unsupported = 0
	overloaded = 0
	impacts = 0
	misses = 0
	last_hit = -1
	last_energy = 0.0
	phase = SLEEP
	revision += 1
	compile()


func _release(i: int, kick: Vector3) -> void:
	hp[i] = 0
	moving[i] = {"v":kick,"spin":(2.0+kick.length())*(1 if i%2 else -1)}
	rubble[i] = Vector4(centers[i].x,centers[i].y,0,0)


# Repeatable scatter of loose masonry. The additional horizontal kinetic
# energy is bounded by a fraction of the potential energy lost in falling.
func _detach(i: int) -> void:
	var speed := sqrt(0.18*Physics.G*maxf(0.0,centers[i].y-SIZE.y*0.5))
	var angle := i*2.39996323
	_release(i,Vector3(0.66*cos(angle),0,sin(angle))*speed)


func _compile_barriers() -> void:
	# Coalesce wall silhouettes horizontally. Players can walk through a
	# full-height opening. Fallen debris is visual and non-load-bearing.
	barriers.clear()
	for i in count:
		if hp[i] == 0 or centers[i].y-SIZE.y*0.5 >= 1.88:
			continue
		var box := Rect2(ORIGIN+Vector2(centers[i].x-SIZE.x/2,-SIZE.z/2),Vector2(SIZE.x,SIZE.z))
		for j in range(barriers.size()-1,-1,-1):
			if box.intersects(barriers[j].grow(0.0001)):
				box = box.merge(barriers[j])
				barriers.remove_at(j)
		barriers.append(box)
	for i in barriers.size():
		barriers[i] = barriers[i].grow(0.26)


func compile() -> void:
	var start := Time.get_ticks_usec()
	bakes += 1
	weak.clear()
	reaction = 0
	reactions.fill(0.0)
	for y in ROWS:
		var begin := y*width
		# Find all vertical paths first so horizontal transfer cannot depend
		# on iteration order, and cannot form a circular support.
		var bed := PackedByteArray()
		bed.resize(width)
		for i in range(begin,begin+width):
			var targets := PackedInt32Array()
			if hp[i] > 0:
				for lower in below[i]:
					if hp[lower] > 0:
						targets.append(lower)
				bed[i-begin] = int(y == 0 or not targets.is_empty())
			paths[i] = targets
		for i in range(begin,begin+width):
			if not hp[i]:
				continue
			var x := i-begin
			if not bed[x]:
				if x>0 and bed[x-1]:
					paths[i].append(i-1)
				if x+1<width and bed[x+1]:
					paths[i].append(i+1)
				if paths[i].is_empty():
					_detach(i)
					unsupported += 1
					continue
			reactions[i] = KG*Physics.G
	for y in range(ROWS-1,-1,-1):
		for lateral in [true,false]:
			for i in range(y*width,(y+1)*width):
				if hp[i] == 0:
					continue
				var contacts: PackedInt32Array = paths[i]
				var side := not contacts.is_empty() and absi(contacts[0]-i)==1
				if lateral != side:
					continue
				var limit := (SHEAR_N if side else CRUSH_N)*(0.4+0.006*hp[i])
				if reactions[i] > limit:
					weak.append(i)
				if y == 0:
					reaction += reactions[i]
				else:
					for q in contacts:
						reactions[q] += reactions[i]/contacts.size()
	delay = DELAY if not weak.is_empty() else 0
	_compile_barriers()
	last_bake_us = Time.get_ticks_usec()-start
	total_bake_us += last_bake_us


func fire(from: Vector3, target: int, kind: int) -> bool:
	if phase != SLEEP or target < 0 or target >= count or kind < 0 or kind >= MASS.size():
		return false
	if not from.is_finite() or from.z < 1.0 or from.length() > 8.0:
		return false
	var delta: Vector3 = centers[target]+Vector3.BACK*(RADIUS[kind]+SIZE.z*0.5)-from
	var seconds := Vector2(delta.x,delta.z).length()/SPEED
	shot = from
	velocity = delta/seconds-ACCEL*seconds*0.5
	preset = kind
	phase = SHOT
	age = 0
	revision += 1
	last_hit = -1
	last_energy = 0.0
	return true


# Sweep the sphere against each nearby face. The distance to a box is
# convex along a chord. Refine first contact, including rounded corners.
func _sweep(a: Vector3, b: Vector3) -> Vector2:
	var radius: float = RADIUS[preset]
	var half := SIZE*0.5
	var span := Vector3.ONE*radius+half
	var low := a.min(b)-span
	var high := a.max(b)+span
	var first := 2.0
	var hit := -1
	if low.z > 0 or high.z < 0:
		return Vector2(-1,first)
	for i in count:
		var c := centers[i]
		if not hp[i] or c.x < low.x or c.x > high.x or c.y < low.y or c.y > high.y:
			continue
		var start := a-c
		var d := b-a
		var lo := 0.0
		var hi := 1.0
		for k in 16:
			var mid := (lo+hi)*0.5
			var p := start+d*mid
			if d.dot(p-p.clamp(-half,half)) > 0:
				hi = mid
			else:
				lo = mid
		var nearest := start+d*hi
		if nearest.distance_squared_to(nearest.clamp(-half,half)) > radius*radius:
			continue
		lo = 0
		for k in 15:
			var mid := (lo+hi)*0.5
			var p := start+d*mid
			if p.distance_squared_to(p.clamp(-half,half)) > radius*radius:
				lo = mid
			else:
				hi = mid
		if hi < first:
			first = hi
			hit = i
	return Vector2(hit,first)


func _impact(i: int) -> void:
	impacts += 1
	last_hit = i
	last_energy = 0.5*MASS[preset]*velocity.length_squared()
	# Game fracture law: distribute a finite normal energy budget over
	# the actual remaining neighbours of the first contact.
	var energy: float = 0.5*MASS[preset]*velocity.z*velocity.z
	var footprint: float = RADIUS[preset]+0.08
	var weights := {}
	var total := 0.0
	for j in count:
		if not hp[j]:
			continue
		var d2 := centers[j].distance_squared_to(centers[i])
		if d2 > 9.0*footprint*footprint:
			continue
		var weight := exp(-0.5*d2/(footprint*footprint))
		weights[j] = weight
		total += weight
	for j in weights:
		var share: float = energy*weights[j]/total
		var damage := floori(share*0.8*100.0/FRACTURE_J)
		if damage < hp[j]:
			hp[j] -= damage
			continue
		var offset: Vector3 = centers[j]-centers[i]
		var dir := (Vector3(0,0.2,-1)+offset*1.8).normalized()
		_release(j,dir*minf(5.0,sqrt(2.0*share*0.15/KG)))
		direct += 1
	compile()


func _fly() -> void:
	var end := shot+velocity*DT+ACCEL*DT*DT*0.5
	var crossing := _sweep(shot,end)
	if crossing.x >= 0:
		shot = shot.lerp(end,crossing.y)
		velocity += ACCEL*DT*crossing.y
		_impact(int(crossing.x))
		phase = BREAK
		return
	shot = end
	velocity += ACCEL*DT
	if shot.z < -2.0 or shot.y < -0.5 or age > 60:
		misses += 1
		revision += 1
		phase = SLEEP


func _settle() -> void:
	for i in moving.keys():
		var body: Dictionary = moving[i]
		var pose: Vector4 = rubble[i]
		var p := Vector3(pose.x,pose.y,pose.z)
		p += body.v*DT+ACCEL*(DT*DT*0.5)
		body.v += ACCEL*DT
		pose.w += body.spin*DT
		var floor_y := (absf(sin(pose.w))*SIZE.x+absf(cos(pose.w))*SIZE.y)*0.5
		if p.y <= floor_y:
			p.y = floor_y
			if body.v.y < -1.2:
				body.v *= Vector3(0.56,-0.22,0.56)
				body.spin *= 0.48
			else:
				moving.erase(i)
		rubble[i] = Vector4(p.x,p.y,p.z,pose.w)


# No timer, matrix, projection or contact walk for an idle assembly.
func tick() -> bool:
	if phase == SLEEP:
		return false
	age += 1
	if phase == SHOT:
		_fly()
	else:
		if delay > 0:
			delay -= 1
			if delay == 0:
				for i in weak:
					_detach(i)
					overloaded += 1
				compile()
		_settle()
		phase = BREAK if delay > 0 else SETTLE
		if moving.is_empty() and delay == 0:
			phase = SLEEP
			revision += 1
	return true


func balanced() -> bool:
	return rubble.size() == direct+unsupported+overloaded and (
		absf(reaction-(count-rubble.size())*KG*Physics.G)<0.00001)
