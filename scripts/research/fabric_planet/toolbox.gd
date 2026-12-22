extends "res://scripts/research/fabric_planet/portable_chest.gd"

# Grid coordinates start at the left hinge corner. A mount owns its captive
# tools. A loose part remains an independent mass even while the box is shut.
const PITCH := 0.08
const TOOLS := ["hammer","wrench"]
const LOOSE := ["hammer","wrench","scrap"]
const ANGLE := PI/7.2
const FRICTION := 0.23
var dims := Vector3i(48,32,24) # clear width, depth and height in cm
var mounts := {} # footprint origin -> part
var partition := {}
var boundary := 0
var lean := 0
var travel := 0.0
var velocity := 0.0
var rigid := {}


static func size_ok(v: Vector3i) -> bool:
	return v.x >= 24 and v.x <= 56 and v.y >= 16 and v.y <= 42 and v.z >= 16 and v.z <= 34


static func grid(v: Vector3i) -> Vector2i:
	return Vector2i(floori(v.x/8.0),floori(v.y/8.0))


static func footprint(kind: String, turn: bool) -> Vector2i:
	var span := Vector2i(2,1)
	if kind == "scrap":
		span = Vector2i.ONE
	elif kind == "tray":
		span = Vector2i(3,2)
	return Vector2i(span.y,span.x) if turn else span


static func point(v: Vector3i, at: Vector2i, span: Vector2i) -> Vector3:
	var offset := Vector2(at) + (Vector2(span)-Vector2(grid(v)))*0.5
	return Vector3(offset.x*PITCH,BASE,-offset.y*PITCH)


static func make_piece(kind: String, item: Dictionary) -> Dictionary:
	var clips := []
	if kind == "tray":
		clips = [{},{}]
	elif kind == "holder":
		clips = [{}]
	return {"kind":kind,"item":item,"clips":clips,"turn":false}


static func tokens(piece: Dictionary) -> Array:
	var items := [piece.item]
	for tool in piece.clips:
		if not tool.is_empty():
			items.append(tool.item)
	return items


static func weight(piece: Dictionary) -> float:
	var kg := 0.0
	for item in tokens(piece):
		kg += Physics.item_kg(item)
	return kg


func parts() -> Array:
	var result := super.parts()
	if boundary:
		result.append(partition)
	for part in mounts.values():
		result.append_array(tokens(part))
	return result


func region(at: Vector2i) -> Rect2i:
	var part: Dictionary = mounts[at]
	return Rect2i(at,footprint(part.kind,part.turn))


func find_origin(cell: Vector2i) -> Vector2i:
	for at in mounts:
		if region(at).has_point(cell):
			return at
	return Vector2i(-1,-1)


static func crosses(line: int, rect: Rect2i) -> bool:
	return line > rect.position.x and line < rect.end.x


func fits(at: Vector2i, piece: Dictionary, ignore := Vector2i(-1,-1)) -> bool:
	if not Rect2i(Vector2i.ZERO,grid(dims)).has_point(at):
		return false
	var rect := Rect2i(at,footprint(piece.kind,piece.turn))
	if not Rect2i(Vector2i.ZERO,grid(dims)).encloses(rect) or crosses(boundary,rect):
		return false
	for other in mounts:
		if other != ignore and region(other).intersects(rect):
			return false
	return true


func valid_slots() -> bool:
	if not cargo.is_empty() or not axle.is_empty() or not size_ok(dims):
		return false
	if boundary < 0 or boundary >= grid(dims).x or partition.is_empty() != (boundary == 0):
		return false
	for at in mounts:
		var part: Dictionary = mounts[at]
		if not fits(at,part,at) or part.item.kind != ("kit" if part.kind == "tray" else "scrap"):
			return false
		for tool in part.clips:
			if not tool.is_empty() and (tool.kind not in TOOLS or tool.item.kind != "scrap"):
				return false
	return true


func incline(direction: int) -> void:
	lean = direction
	travel = 0.0
	velocity = 0.0


func slide(dt: float) -> bool:
	if lean == 0:
		return false
	# Fixed-angle incline with dry friction. Sweep one cell at a time,
	# downhill first so a row of touching pieces moves as a group.
	var acceleration := 9.81 * (sin(ANGLE) - FRICTION*cos(ANGLE))
	travel += dt * (velocity + 0.5*acceleration*dt)
	velocity += acceleration * dt
	if travel < PITCH:
		return false
	travel -= PITCH
	var moved := false
	var ordered := mounts.keys()
	ordered.sort_custom(func(a,b): return a.x*lean > b.x*lean)
	for at in ordered:
		var part: Dictionary = mounts[at]
		if part.kind not in LOOSE:
			continue
		var dest: Vector2i = at + Vector2i(lean,0)
		if (boundary and (at.x < boundary) != (dest.x < boundary)) or not fits(dest,part,at):
			continue
		mounts.erase(at)
		mounts[dest] = part
		moved = true
	if not moved:
		velocity = 0.0
		travel = 0.0
	return moved


# Aggregate fixed masses about the box base. Keep diagonal moments about
# local axes. The moving lid and sliding pieces are evaluated separately.
static func _add(sum: Dictionary, kg: float, p: Vector3, extent: Vector3) -> void:
	var square := p*p + extent*extent/12.0
	sum.kg += kg
	sum.first += p*kg
	sum.inertia += (Vector3.ONE*(square.x+square.y+square.z)-square)*kg
	sum.count += 1


static func clip_position(kind: String, index: int, turn: bool) -> Vector3:
	var delta := Vector3(0,0.073,0.037-index*0.074) if kind == "tray" else Vector3(0,0.056,0)
	return delta.rotated(Vector3.UP,PI/2 if turn else 0.0)


func compile_frame() -> void:
	rigid = {"kg":0.0,"first":Vector3.ZERO,"inertia":Vector3.ZERO,"count":0}
	var dim := Vector3(dims)*0.01
	_add(rigid,Physics.item_kg(body),Vector3.UP*(dim.z+0.08)*0.5,
		Vector3(dim.x+0.08,dim.z+0.08,dim.y+0.08))
	if boundary:
		var x := (boundary-grid(dims).x*0.5)*PITCH
		_add(rigid,Physics.item_kg(partition),Vector3(x,BASE+dim.z*0.45,0),Vector3(0.008,dim.z*0.9,dim.y))
	for at in mounts:
		var part: Dictionary = mounts[at]
		if part.kind in LOOSE:
			continue
		var span := region(at).size
		var base := point(dims,at,span)
		_add(rigid,Physics.item_kg(part.item),base+Vector3.UP*0.02,Vector3(span.x*PITCH,0.04,span.y*PITCH))
		for i in part.clips.size():
			var tool: Dictionary = part.clips[i]
			if not tool.is_empty():
				_add(rigid,Physics.item_kg(tool.item),base+clip_position(part.kind,i,part.turn),
					Vector3(0.05,0.04,0.14) if part.turn else Vector3(0.14,0.04,0.05))


func load_at_base() -> Dictionary:
	if rigid.is_empty():
		compile_frame()
	var sum := rigid.duplicate()
	for at in mounts:
		var part: Dictionary = mounts[at]
		if part.kind not in LOOSE:
			continue
		var span := region(at).size
		_add(sum,Physics.item_kg(part.item),point(dims,at,span)+Vector3.UP*0.03,
			Vector3(span.x*PITCH,0.06,span.y*PITCH))
	if lid != null:
		var length := (dims.y+8)*0.01
		var z := sin(lid.angle)
		var projected := Vector3((dims.x+8)*0.01,length*z,length*cos(lid.angle))
		_add(sum,lid.mass,Vector3(0,(dims.z+8)*0.01+z*length/2,(1.0-cos(lid.angle))*length/2),projected)
	return {"kg":sum.kg,"center":sum.first/sum.kg,"inertia":sum.inertia}


func report() -> Dictionary:
	var c := super.report()
	c.erase("inertia")
	var shapes := []
	if accessible():
		for at in mounts:
			var part: Dictionary = mounts[at]
			var types := []
			for tool in part.clips:
				types.append(tool.get("kind",""))
			shapes.append([at,part.kind,part.turn,types])
	c.rig = {"dims":dims,"lean":lean,"line":boundary if accessible() else 0,"shapes":shapes}
	return c
