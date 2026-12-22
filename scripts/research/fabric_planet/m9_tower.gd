extends "res://scripts/research/fabric_planet/m8_house.gd"
## Shock travels through the deck actually contacted by falling debris.
## No timer or level sequence is used to trigger structural failure.
const LEVELS := 5
const TOP := LEVELS-1
const MIN_SPEED := 1.6
const WORK_SHARE := 0.65
const CRUSH_DISTANCE := 0.0045
const GUIDED := [Vector2(3,0.66),Vector2(0.46,0.95),Vector2(5.55,0.95)]
var levels: int
var secondary := true
var layer := 2
var damage := {} # irreversible work per pair of bearings, in joules
var history := []
var contacts := 0
var events := []
var peak := 0
var last_shock := {}
var _parked := {}
var _standing := {}
var _shock := {}
var _watch := []


func _init(floors := LEVELS) -> void:
	assert(floors>=1 and floors<=40)
	levels = floors


func _isolate(node: Node) -> void:
	if node is PhysicsBody3D:
		node.collision_layer = layer
		node.collision_mask = layer | 1


func _bearing(level: int) -> Wall:
	var w := Wall.new()
	w.strength = Wall.STRENGTH+(levels-1-level)*250000.0
	return w


func _stroke() -> float:
	return CRUSH_DISTANCE


func setup(cache: Dictionary) -> void:
	child_entered_tree.connect(_isolate)
	debris.child_entered_tree.connect(_isolate)
	add_child(debris)
	debris.color = fragment_color
	for level in levels:
		for face in 2:
			var w := _bearing(level)
			var sign_z := 1-2*face
			w.position = Vector3(-3*sign_z,level*HEIGHT,sign_z*(SPAN/2-Slab.D))
			w.rotation.y = face*PI
			add_child(w)
			w.child_entered_tree.connect(_isolate)
			w.setup(cache)
			walls.append(w)
			stock += w.slab.mass
			var end_key := _end_key(level,face)
			_end_panel(end_key,-sign_z)
			ends[end_key].body.position = Vector3(-3.10*sign_z,level*HEIGHT,0)
		_deck(level)
		decks[level].position = Vector3(0,(level+1)*HEIGHT-THICK/2,0)
		decks[level].set_meta("deck_level",level)
		stock += deck_mass()
	_reactions()


# Even keys have a door in the M8 blueprint. All upper panels have windows.
func _end_key(level: int,face: int) -> int:
	return face*2 if level==0 else 4*(level-1)+face*2+1


func _reactions() -> void:
	var above := Vector2.ZERO
	for level in range(levels-1,-1,-1):
		if decks.has(level):
			above += Vector2.ONE*(_deck_weight(level)/2)
			if secondary:
				above += _standing.get(level,Vector2.ZERO)
		for face in 2:
			var wall := walls[2*level+face]
			if not wall.live:
				continue
			visits += 1
			wall.loaded(above[face])
			if decks.has(level) and damage.has(level) and wall.area>0:
				wall.ratio += damage[level][face]/(_stroke()*wall.strength*wall.area)
			above[face] += wall.slab.mass
		for face in 2:
			var id := _end_key(level,face)
			if ends.has(id):
				above += Vector2.ONE*(ends[id].kg/2)


func _resolve(index: int) -> void:
	_reactions()
	var wall := walls[index]
	if wall.area<=0 or wall.ratio>1:
		_fail(index,"shot",0.0,wall.ratio)


func _fail(i: int,cause: String,work: float,ratio: float) -> void:
	var level := i/2
	history.append({"cause":cause,"floor":level+1,"face":i%2,"tick":frames,
		"shot":hits,"joules":work,"ratio":ratio,"live":debris.active.size()})
	_release_wall(i,true)
	_release_above(level,i%2)


func _release_above(level: int,failed_face: int) -> void:
	for y in range(level,levels):
		_parked.erase(y)
		_standing.erase(y)
		if decks.has(y):
			_drop_strips(y,1-2*failed_face)
		if y==level:
			continue
		for face in 2:
			var id := _end_key(y,face)
			if ends.has(id):
				var end: Dictionary = ends[id]
				var outward := Vector3.RIGHT*(2*face-1)
				_queue_panel(end.parts,end.body,outward*1.1,Vector3(0,0,-outward.x),end_color)
				end.body.free()
				ends.erase(id)
			if walls[2*y+face].live:
				_release_wall(2*y+face)
	_wake_released(level)
	_reactions()


func _wake_released(level: int) -> void:
	# Fragments parked on lost supports must not remain suspended.
	for k in range(debris.parked.size()-1,-1,-1):
		var g: Dictionary = debris.parked[k]
		if g.body.position.y>(level+1)*HEIGHT-THICK:
			debris.unpark(k)
			_monitor(debris.active.back())


func _monitor(g: Dictionary) -> void:
	var b: RigidBody3D = g.body
	b.max_contacts_reported = 16
	b.contact_monitor = true
	g.touch = 0
	b.linear_damp = 0.08
	g.vy = b.linear_velocity.y
	g.seat = -1
	g.seen = {}
	g.age = 0
	b.body_entered.connect(_enter.bind(g))
	b.body_exited.connect(_exit.bind(g))
	_watch.append(g)


func _enter(other: Node,g: Dictionary) -> void:
	# During physics callbacks only record observations. Shape removal and
	# structural changes happen on the next fixed tick.
	g.touch += 1
	if other.get_parent()!=self or not other.has_meta("deck_level"):
		return
	var level: int = other.get_meta("deck_level")
	var b: RigidBody3D = g.body
	if b.position.y<other.position.y:
		return
	g.seat = level
	if g.seen.has(level) or g.vy> -MIN_SPEED:
		return
	g.seen[level] = true
	var work: float = 0.5*g.kg*g.vy*g.vy*WORK_SHARE
	var event := {"floor":level+1,"kg":g.kg,"speed":-g.vy,"joules":work,"tick":frames,
		"z":b.position.z,"shot":hits}
	events.append(event)
	contacts += 1
	last_shock = event
	if secondary:
		_shock[level] = _shock.get(level,Vector2.ZERO)+_shares(b.position.z)*work


func _exit(other: Node,g: Dictionary) -> void:
	g.touch -= 1
	if other.has_meta("deck_level") and other.get_meta("deck_level")==g.seat:
		g.seat = -1


func _shares(z: float) -> Vector2:
	var front := clampf(0.5+z/(SPAN-Slab.D),0,1)
	return Vector2(front,1-front)


func _transfer() -> void:
	var rest := _parked.duplicate()
	for g in _watch:
		var b: RigidBody3D = g.body
		g.vy = b.linear_velocity.y
		var slow: bool = g.touch>0 and b.linear_velocity.length_squared()<0.0196 and debris.frames>36
		b.linear_damp = 15.0 if slow else 0.08
		b.angular_damp = 25.0 if slow else 1.2
		g.age = g.age+1 if g.seat>=0 and b.linear_velocity.length_squared()<0.09 else 0
		if g.age>=12 and decks.has(g.seat):
			rest[g.seat] = rest.get(g.seat,Vector2.ZERO)+_shares(b.position.z)*g.kg
	if not secondary:
		return
	if rest==_standing and _shock.is_empty():
		return
	_standing = rest
	for level in _shock:
		if decks.has(level):
			damage[level] = damage.get(level,Vector2.ZERO)+_shock[level]
	_reactions()
	# Test only the surviving supports. A contact loads the two bearings
	# in proportion to the projected centre on the span.
	for y in range(levels-1,-1,-1):
		if not decks.has(y):
			continue
		var impulse_work: Vector2 = _shock.get(y,Vector2.ZERO)
		for face in 2:
			var i := y*2+face
			var w := walls[i]
			var ratio := w.ratio
			if ratio>1:
				_fail(i,"impact" if impulse_work[face]>0 else "weight",impulse_work[face],ratio)
				break
	_shock.clear()


func step(dt: float) -> void:
	_transfer()
	var prior := debris.active.size()
	super.step(dt)
	for i in range(prior,debris.active.size()):
		_monitor(debris.active[i])
	peak = maxi(peak,debris.active.size())
	if debris.active.is_empty() and pending.is_empty():
		_parked = _standing.duplicate()
		_watch.clear()
