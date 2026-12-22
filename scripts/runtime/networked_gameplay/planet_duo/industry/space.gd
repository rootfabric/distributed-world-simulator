extends "res://scripts/runtime/networked_gameplay/planet_duo/build_space.gd"

# The timetable is the low byte. Placement revisions never alter ferry motion.
const BUILT := 256
const SHUT := 512
const HALL := 1024
const SHOP := 2048
const REV := 4096
const ENTRY := Vector2(25,-2.4)
const INNER := Vector2(25,-5.9)
const MILL := Vector2(27.7,-8.2)
const GEN := Vector2(28,-4.0)
const LAMP := Vector2(25,-8.8)
const HATCH := 0.84
const PANES := Vector2(26.65,28.55)


# A passenger can start disembarking between the last published frame and T.
# Never advance a sailing frame on the strength of a stale deck assignment.
static func on_deck(routes: Dictionary) -> bool:
	for r in routes.values():
		if r.wait != "" or r.owner != "C" or r.state.domain != "ship":
			return false
	return not routes.is_empty()


static func leg(v: int) -> int:
	return v & 255


func _select(v: int) -> void:
	if current == v:
		return
	current = -1
	super._select(leg(v))
	current = v
	# The shore patch uses the same planet-fixed metres as the sailing game.
	add("site","planet",Transform3D(Basis.IDENTITY,Vector3(24,0,0)),
		AABB(Vector3(0,-1,-10),Vector3(6,6,10)),"A")
	if v & BUILT:
		add("hall","site",Transform3D(Basis.IDENTITY,Vector3(1,0,ENTRY.y)),
			AABB(Vector3(-1,-1,-7.4),Vector3(5,5,7.4)),"D" if v & HALL else "A")
		add("shop","hall",Transform3D(Basis.IDENTITY,Vector3(0,0,INNER.y-ENTRY.y)),
			AABB(Vector3(-1,-1,-3.9),Vector3(5,5,3.9)),"E" if v & SHOP else nodes.hall.server)


func frame(pos: Vector2, v: int) -> Dictionary:
	var data := super.frame(pos,v)
	data.ship_x = ship(leg(v))
	data.door_open = not (v & SHUT)
	return data


static func doorway(x: float) -> bool:
	return absf(x-25.0) < HATCH


static func sight(a: Vector2, b: Vector2, v: int, glass := true) -> bool:
	if not (v & BUILT):
		return true
	for z in [ENTRY.y, INNER.y, -9.8]:
		if (a.y < z) == (b.y < z):
			continue
		var x := lerpf(a.x,b.x,(z-a.y)/(b.y-a.y))
		if x < 24.0 or x > 29.0:
			continue
		if z == -9.8:
			return false
		if doorway(x) and (z == INNER.y or not (v & SHUT)):
			continue
		if not glass or x < PANES.x or x > PANES.y:
			return false
	for x in [24.0,29.0]:
		if (a.x < x) != (b.x < x):
			var z := lerpf(a.y,b.y,(x-a.x)/(b.x-a.x))
			if z >= -9.8 and z <= ENTRY.y:
				return false
	return true


static func clear_floor(p: Vector2, v: int) -> bool:
	if not (v & BUILT):
		return true
	if p.y <= ENTRY.y+RADIUS and p.y >= -9.8-RADIUS and (absf(p.x-24)<RADIUS or absf(p.x-29)<RADIUS):
		return false
	if p.x < 24 or p.x > 29:
		return true
	if p.y <= -9.8+RADIUS:
		return false
	if absf(p.y-ENTRY.y)<RADIUS and (v & SHUT or absf(p.x-25) > HATCH-RADIUS):
		return false
	if absf(p.y-INNER.y)<RADIUS and absf(p.x-25)>HATCH-RADIUS:
		return false
	return true


func integrate(pos: Vector2, axis: Vector2, v: int) -> Vector2:
	var target := super.integrate(pos,axis,leg(v))
	if not (v & BUILT):
		return target
	var side := Vector2(target.x,pos.y)
	if not clear_floor(side,v):
		side = pos
	var next := Vector2(side.x,target.y)
	return next if clear_floor(next,v) else side
