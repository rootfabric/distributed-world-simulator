extends RefCounted

# Registered only by the Earth range in its M3 and client processes.
static var earth_walls := {}
static var earth_wall_radius := {}
# Pedestrian-only providers. Keeping them out of nearby_solids prevents
# a vehicle from colliding with its own geometry in EarthKart.blocked().
static var earth_vehicles := {}
static var earth_floor = null
static var moon_floor = null
const MoonSite = preload("res://scripts/world/moon_range/site.gd")
var _floor_override = null
var _floor:
	get: return _floor_override if _floor_override != null else earth_floor


# Spatial workers return planar metres walked this tick. Prediction and M3
# use the same radial frame, body clearance and sweep through the CSG field.
const CLIMB_SPEED_MPS := 6.0
const HEAD_M := 1.82
# 2/3 of standing height at Earth gravity, accounting for the fixed tick.
const EARTH_JUMP_SPEED_MPS := 4.8
const STEP_M := 0.52
const MOON_STEP_M := 0.34
const SNAP_M := STEP_M + 0.002
const CONTACT_M := 0.001
const BODY_RADIUS_M := 0.16


# Adjacent scoops can leave a small positive value in the middle of
# empty space. Only the sign is meaningful there. A trilinear cell
# attains its extrema at corners, including after clipping to the body.
static func _knots(lo: float, hi: float, pitch: float) -> PackedFloat64Array:
	var points := PackedFloat64Array([lo])
	for i in range(floori(lo / pitch) + 1, ceili(hi / pitch)):
		points.append(i * pitch)
	points.append(hi)
	return points


func _hill_fits(feet: Vector3) -> bool:
	var pitch: float = earth_floor.hill.FINE
	# Leave room for the existing step probes below the shins. The
	# upper section includes the entire starting sphere of the eye.
	var xs := _knots(feet.x - BODY_RADIUS_M, feet.x + BODY_RADIUS_M, pitch)
	var ys := _knots(feet.y + 0.20, feet.y + 1.65 + BODY_RADIUS_M, pitch)
	var zs := _knots(feet.z - BODY_RADIUS_M, feet.z + BODY_RADIUS_M, pitch)
	for x in xs:
		for z in zs:
			for y in ys:
				if earth_floor.distance(Vector3(x, y, z)) < 0.0:
					return false
	return true


func _body_fits(feet: Vector3, up: Vector3) -> bool:
	if _floor.distance(feet + up * HEAD_M) < -CONTACT_M:
		return false
	if _floor_override != null:
		for h in [0.25, 0.58, 0.91, 1.24, 1.57]:
			if _floor.distance(feet + up * h) < BODY_RADIUS_M:
				return false
		return true
	for h in [0.25, 0.58, 0.91, 1.24, 1.57, 1.65]:
		var gap: float = earth_floor.distance(feet + up * h)
		if gap < BODY_RADIUS_M:
			if gap <= 0.0 or earth_floor.hill == null or not earth_floor.hill.contains(feet):
				return false
			return _hill_fits(feet)
	return true


# Locate the last clear point on a bracketing segment. The sign may
# change more than once in a column with a surface above a tunnel.
func _contact(feet: Vector3, up: Vector3, height: float, dy: float) -> float:
	var clear := 0.0
	var solid := dy
	for i in 12:
		var mid := (clear + solid) * 0.5
		if _floor.distance(feet + up * (height + mid)) < 0.0:
			solid = mid
		else:
			clear = mid
	return clear


# Boxes on the range already include 25 cm of horizontal body clearance.
# Gather once per tick, including for vertical-only motion after a collapse.
# Obstacle boxes include clearance for the walking centre. Vehicles use
# their own dimensions and must remove exactly that same clearance.
const WALK_CLEARANCE := Vector3(0.25,0,0.25)


static func walking_box(solid: AABB) -> AABB:
	return AABB(solid.position-WALK_CLEARANCE,solid.size+2*WALK_CLEARANCE)


static func solid_box(walking: AABB) -> AABB:
	return AABB(walking.position+WALK_CLEARANCE,walking.size-2*WALK_CLEARANCE)


static func nearby_solids(bounds: AABB) -> Array[AABB]:
	var boxes: Array[AABB] = []
	var center := bounds.get_center()
	for key: Vector2 in earth_walls:
		var radius: float = earth_wall_radius.get(key,6.0)
		if absf(center.x - key.x) > radius + bounds.size.x or absf(center.z - key.y) > radius + bounds.size.z:
			continue
		for box: AABB in earth_walls[key]:
			if bounds.intersects(box):
				boxes.append(box)
	if earth_floor != null and earth_floor.hill != null and not earth_floor.hill.blocks.is_empty():
		earth_floor.hill.append_obstacles(bounds, boxes)
	return boxes


static func _over(p: Vector3, box: AABB) -> bool:
	return p.x > box.position.x and p.x < box.end.x and p.z > box.position.z and p.z < box.end.z


static func _depth(p: Vector3, box: AABB) -> float:
	return minf(minf(p.x - box.position.x, box.end.x - p.x),
		minf(p.z - box.position.z, box.end.z - p.z))


# Use the exact longitude/latitude and rounding that will be published.
# Away from spawn, one tangent metre need not be one chart metre.
static func _chart(feet: Vector3) -> Vector3:
	var p: Vector3 = earth_floor.map.inverse(feet)
	return p.snapped(Vector3(0.000001, 0.00001, 0.000001))


# Limit the vertical sweep to the first support or ceiling, independent
# of fragment order. The chart and the range differ by <1 mm locally.
static func _vertical(p: Vector3, dy: float, boxes: Array[AABB]) -> float:
	for box in boxes:
		# The last horizontal substep is rounded to micrometres in the record.
		var at_edge := dy < 0 and absf(p.y - box.end.y) < CONTACT_M and _over(p, box.grow(CONTACT_M))
		if not at_edge and not _over(p, box):
			continue
		if dy < 0 and box.end.y <= p.y + CONTACT_M:
			dy = maxf(dy, box.end.y - p.y)
		elif dy > 0 and box.position.y >= p.y + HEAD_M - CONTACT_M:
			dy = minf(dy, box.position.y - p.y - HEAD_M)
	return dy


func _moon_step(feet: Vector3, up: Vector3, travel: Vector3, can_step: bool) -> Vector3:
	var target := feet + travel
	if _floor.distance(target) < -CONTACT_M:
		if not can_step or _floor.distance(target + up * MOON_STEP_M) < 0.0:
			return feet
		var lift := MOON_STEP_M + _contact(target + up * MOON_STEP_M, up, 0.0, -MOON_STEP_M)
		target += up * lift
	# Follow shallow downhill slopes at walking speed. Otherwise lunar
	# gravity keeps the walker airborne and prevents the next uphill step.
	elif can_step and _floor.distance(target-up*.10) < 0.:
		target += up * _contact(target,up,0.,-.10)
	if not _body_fits(target, up):
		return feet
	if _floor.hill != null and not _floor.hill.blocks.is_empty():
		var gap: float = _floor.hill.clearance(target)
		if gap < 0.32 and gap < _floor.hill.clearance(feet):
			return feet
	return target


func _horizontal_step(feet: Vector3, up: Vector3, travel: Vector3, chart: Vector3,
		boxes: Array[AABB], edited: bool, can_step: bool, first_vehicle: int) -> Vector3:
	var target := feet + travel
	var goal := _chart(target) if not boxes.is_empty() else chart
	var lift := 0.0
	for index in boxes.size():
		var box := boxes[index]
		if not _over(goal, box) or box.position.y >= chart.y + HEAD_M - CONTACT_M:
			continue
		var rise := box.end.y - chart.y
		if rise <= CONTACT_M:
			continue
		# A low chassis is not a stair. Jumping onto its top still uses _vertical.
		if index >= first_vehicle or not can_step or rise > STEP_M + CONTACT_M:
			# A newly fallen fragment may already cover the player. Permit escape.
			if _depth(goal, box) < _depth(chart, box):
				continue
			return feet
		lift = maxf(lift, rise)
	if edited:
		# Test the leading edge of the foot as well as its centre. Otherwise
		# the shin meets a vertical fold before the centre can step onto it.
		for probe: Vector3 in [target, target + travel.normalized() * 0.19]:
			if earth_floor.distance(probe + up * lift) >= -CONTACT_M:
				continue
			if not can_step or earth_floor.distance(probe + up * STEP_M) < 0.0:
				return feet
			lift = STEP_M + _contact(probe + up * STEP_M, up, 0.0, lift - STEP_M)
	if lift > 0:
		if _vertical(chart, lift, boxes) < lift or _vertical(goal, lift, boxes) < lift:
			return feet
		if edited and not _body_fits(feet + up * lift, up):
			return feet
	target += up * lift
	if edited and not _body_fits(target, up):
		return feet
	if can_step and lift == 0.0:
		var drop := _vertical(goal, -SNAP_M, boxes)
		if not edited:
			drop = maxf(drop, -chart.y)
		elif earth_floor.distance(target + up * drop) <= 0.0:
			drop = _contact(target, up, 0.0, drop)
		if drop > -SNAP_M and (not edited or _body_fits(target + up * drop, up)):
			target += up * drop
	return target


# Store the support in chassis space. Recomputing it from a rounded player
# position every tick would accumulate drift even when no one is walking.
var _deck_contacts := {}
const MAX_GRID_SHIFT := 2.5


func _deck_contact(actor: String, start: Vector3, old: Dictionary, vy: float) -> Dictionary:
	var cached: Dictionary = _deck_contacts.get(actor,{})
	_deck_contacts.erase(actor)
	if actor.is_empty() or vy != 0.0 or _floor_override != null:
		return {}
	if cached:
		if cached.session != old.get("transport_session_id"):
			return {}
		if start.distance_to(cached.point) <= CONTACT_M:
			return cached
	# A region handoff or a replay can replace the world position. Only
	# restore from an explicit vehicle anchor, never from proximity alone.
	for source in earth_vehicles:
		if not "deck_local" in source or not source.deck_local.has(actor):
			continue
		if "deck_session" in source and source.deck_session.get(actor) != old.get("transport_session_id",""):
			continue
		var anchor: Vector3 = source.deck_local[actor]
		var motion: Dictionary = source.shown if "shown" in source else source.rig.state
		var target: Vector3 = source.rig.pose(motion) * anchor
		if absf(start.y-target.y) <= STEP_M and start.distance_to(target) <= MAX_GRID_SHIFT:
			return {"id":source.get_instance_id(),"anchor":anchor}
	return {}


func _walking_scene(query: AABB, boxes: Array[AABB], decks: Array, actor: String) -> int:
	boxes.assign(nearby_solids(query))
	for group in ["item_obstacles", "timber_obstacles"]:
		if group in _floor:
			for obstacle: AABB in _floor.get(group):
				if query.intersects(obstacle):
					boxes.append(obstacle)
	var first := boxes.size()
	decks.clear()
	for source in earth_vehicles:
		var begin := boxes.size()
		var end: int = source.append_walking_boxes(query, boxes, actor)
		# Loose bodies block walking, but never carry a rider with the chassis.
		if end > begin:
			var motion: Dictionary = source.shown if "shown" in source else source.rig.state
			decks.append({"first":begin,"end":end,"id":source.get_instance_id(),"source":source,
				"pose":source.rig.pose(motion)})
	return first


static func _on_deck(p: Vector3, deck: Dictionary, boxes: Array[AABB]) -> bool:
	# On a slope the top of a world AABB is higher than the actual
	# footrest. Test the carried point against the original local boxes.
	if not deck.pose.basis.y.is_equal_approx(Vector3.UP):
		var local: Vector3 = deck.pose.affine_inverse()*p
		var bounds: Array[AABB] = []
		var end: int = deck.source.rig.append_walking_boxes({"x":0.0,"z":0.0,"h":0.0},
			AABB(local,Vector3.ZERO).grow(CONTACT_M*2),bounds,true)
		for i in end:
			if absf(local.y-bounds[i].end.y) <= CONTACT_M and _over(local,bounds[i]):
				return true
	for i in range(deck.first,deck.end):
		if absf(p.y-boxes[i].end.y) <= CONTACT_M and _over(p,boxes[i]):
			return true
	return false


static func _blocks_body(p: Vector3, box: AABB) -> bool:
	return box.end.y > p.y+CONTACT_M and box.position.y < p.y+HEAD_M-CONTACT_M


# Reject displacement through a wall or another vehicle. A newly overlapping
# body may be exited, but a crushed walker cannot teleport through a barrier.
func _clear_shift(p: Vector3, to: Vector3, boxes: Array[AABB], first: int, carrier := {}) -> bool:
	var distance := p.distance_to(to)
	if distance > MAX_GRID_SHIFT:
		return false
	for i in boxes.size():
		var box := boxes[i]
		if not _blocks_body(p,box):
			continue
		if carrier and i >= carrier.first and i < carrier.end:
			# The chassis moves with the feet. Its new world boxes cannot
			# obstruct the path between the old and the new anchor.
			if _over(to,box) and not _local_clear(carrier,to):
				return false
			continue
		if _over(to,box):
			return false
		if i >= first and _over(p,box):
			continue
		var y := box.get_center().y
		if box.grow(-0.00001).intersects_segment(Vector3(p.x,y,p.z),Vector3(to.x,y,to.z)) != null:
			return false
	var steps := maxi(1,ceili(distance/.1))
	for i in range(1,steps+1):
		var q := p.lerp(to,float(i)/steps)
		var at: Vector3 = _floor.map.point(q.x,q.y,q.z)
		if _floor.near(at) and not _body_fits(at,_floor.map.basis(q.x,q.z).y):
			return false
	return true


# World-aligned boxes grow during turns. Resolve ambiguous overlaps against
# the unrotated chassis only, excluding loose bodies from this local test.
func _local_clear(deck: Dictionary, point: Vector3) -> bool:
	var feet: Vector3 = deck.pose.affine_inverse() * point
	var probe := AABB(feet,Vector3.UP*HEAD_M).grow(CONTACT_M)
	var bounds: Array[AABB] = []
	var end: int = deck.source.rig.append_walking_boxes({"x":0.0,"z":0.0,"h":0.0},probe,bounds,true)
	for i in end:
		if _blocks_body(feet,bounds[i]) and _over(feet,bounds[i]):
			return false
	return true


func _vehicle_shift(p: Vector3, boxes: Array[AABB], first: int, decks: Array, contact: Dictionary, overlap: bool) -> Vector3:
	for deck in decks:
		if deck.id != contact.get("id"):
			continue
		var target: Vector3 = deck.pose * contact.anchor
		if _on_deck(target,deck,boxes) and _clear_shift(p,target,boxes,first,deck):
			return target
	if not overlap:
		return p
	# The walking capsule is already accounted for in each box. Find the
	# shortest exit from their union, including stationary pedestrians.
	var best := p
	var limit := INF
	for i in range(first,boxes.size()):
		var box := boxes[i]
		if not _blocks_body(p,box):
			continue
		for axis in [0,2]:
			for edge in [box.position[axis]-CONTACT_M,box.end[axis]+CONTACT_M]:
				var at := p
				at[axis] = edge
				var d := p.distance_squared_to(at)
				if d < limit and _clear_shift(p,at,boxes,first):
					best = at
					limit = d
	return best


func project_excavation(old: Dictionary, next: Dictionary, input: Dictionary, dt: float) -> void:
	if moon_floor != null and MoonSite.contains(old.position.x):
		_floor_override = moon_floor
		_project_ground(old,next,input,dt,MoonSite.G)
		_floor_override = null
		return
	_project_ground(old,next,input,dt,_gravity_mps2)


func _project_ground(old: Dictionary, next: Dictionary, input: Dictionary, dt: float, gravity: float) -> void:
	if _floor == null:
		return
	var prev: Dictionary = old.position
	var pos: Dictionary = next.position
	var dx := float(pos.x) - float(prev.x)
	var dz := float(pos.z) - float(prev.z)
	# Geographic coordinates curve even when neither player is digging.
	var map = _floor.map
	var local: Basis = map.basis(prev.x, prev.z)
	var feet: Vector3 = map.point(prev.x, prev.y, prev.z)
	var up := local.y
	var travel := local.x * dx + local.z * dz
	var moving := travel.length_squared() > 1e-16
	var edited: bool = _floor.near(feet)
	var vy := float(old.get("velocity", {}).get("y", 0.0))
	var start := Vector3(prev.x, prev.y, prev.z)
	var bounds := AABB(start, Vector3.UP * HEAD_M).expand(start + Vector3(dx, 0, dz))
	var lunar := _floor_override != null
	var first_vehicle := 0
	var boxes: Array[AABB] = []
	var actor: String = old.get("logical_player_id","")
	var decks := []
	var contact := _deck_contact(actor,start,old,vy)
	var carried := false
	if not lunar:
		var query := bounds.grow(maxf(STEP_M, absf(vy) * dt) + 0.1)
		first_vehicle = _walking_scene(query,boxes,decks,actor)
		var overlap := false
		for i in range(first_vehicle,boxes.size()):
			if _over(start,boxes[i]) and _blocks_body(start,boxes[i]):
				overlap = true
				break
		if overlap or contact:
			first_vehicle = _walking_scene(query.grow(MAX_GRID_SHIFT),boxes,decks,actor)
			var shift := _vehicle_shift(start,boxes,first_vehicle,decks,contact,overlap)
			for deck in decks:
				if contact.get("id") == deck.id and shift.is_equal_approx(deck.pose*contact.anchor):
					carried = _on_deck(shift,deck,boxes)
					break
			if shift != start:
				start = shift
				local = map.basis(start.x,start.z)
				feet = map.point(start.x,start.y,start.z)
				up = local.y
				travel = local.x * dx + local.z * dz
				edited = _floor.near(feet)
	if not edited and not carried and (boxes.is_empty() or prev.y < -CONTACT_M):
		if moving and (absf(prev.x) > 120.0 or absf(prev.z) > 120.0):
			var dest: Vector3 = map.inverse_step(feet + travel, local)
			pos.x = snappedf(dest.x, 0.000001)
			pos.z = snappedf(dest.z, 0.000001)
		# Never reset a falling/ascending player to the uncut plane while
		# the client is still receiving the chunks around the player.
		# A step off the last edited tile can leave a submillimetre
		# penetration. Match the contact tolerance used on that tile.
		if prev.y < -CONTACT_M:
			next.position = prev.duplicate()
			next.velocity = {"x":0.0, "y":0.0, "z":0.0}
		return

	var initial := feet
	var floor_gap: float = _floor.distance(feet) if edited else prev.y
	if not lunar and edited and moving and floor_gap > CONTACT_M:
		var toe: float = earth_floor.distance(feet + travel.normalized() * 0.19)
		if absf(toe) <= CONTACT_M:
			floor_gap = toe
	var grounded := vy <= 0.0 and (carried or floor_gap <= CONTACT_M or _vertical(start, -0.002, boxes) >= -CONTACT_M)
	if not lunar and input.get("jump_pressed", false) and prev.y < -CONTACT_M:
		vy = CLIMB_SPEED_MPS
	elif grounded:
		vy = (PLAYGROUND_JUMP_SPEED_MPS if lunar else EARTH_JUMP_SPEED_MPS) if input.get("jump_pressed", false) else 0.0
	else:
		vy = maxf(-55.0, vy - gravity * dt)
	var dy := vy * dt
	# Bound each probe interval well below one 25 cm terrain sample.
	var steps := maxi(1, ceili(maxf(absf(dy), travel.length()) / 0.10))
	var step := travel / steps
	dy /= steps
	for i in steps:
		var chart := _chart(feet) if not boxes.is_empty() else start + local.transposed() * (feet - initial)
		if dy != 0.0:
			var height := HEAD_M if dy > 0.0 else 0.0
			var allowed := _vertical(chart, dy, boxes)
			if edited and _floor.distance(feet + up * (height + allowed)) < 0.0:
				allowed = _contact(feet, up, height, allowed)
			elif not edited:
				allowed = maxf(allowed, -chart.y)
			feet += up * allowed
			chart.y += allowed
			if allowed != dy:
				vy = 0.0
				dy = 0.0
		if moving and lunar:
			feet = _moon_step(feet, up, step, grounded and vy <= 0.0)
		elif moving:
			var can_step: bool = grounded and vy == 0.0 and not input.get("jump_pressed", false)
			var moved := _horizontal_step(feet, up, step, chart, boxes, edited, can_step, first_vehicle)
			if moved == feet and dx != 0 and dz != 0:
				# Keep the tangential component when walking into a wall.
				var along_x := local.x * (dx / steps)
				moved = _horizontal_step(feet, up, along_x, chart, boxes, edited, can_step, first_vehicle)
				if moved == feet:
					moved = _horizontal_step(feet, up, step - along_x, chart, boxes, edited, can_step, first_vehicle)
					next.velocity.x = 0.0
				else:
					next.velocity.z = 0.0
			feet = moved
	if moving and (feet - initial).cross(up).length_squared() > 1e-16:
		var target: Vector3 = map.inverse_step(feet, local)
		target = target.snapped(Vector3(0.000001, 0.00001, 0.000001))
		pos.x = target.x
		pos.z = target.z
		pos.y = target.y
	else:
		pos.x = start.x
		pos.z = start.z
		pos.y = snappedf(start.y + (feet - initial).dot(up), 0.00001)
		next.velocity.x = 0.0
		next.velocity.z = 0.0
	next.velocity.y = _canonical_zero(vy)
	if vy == 0.0 and not decks.is_empty():
		var point := Vector3(pos.x,pos.y,pos.z)
		for deck in decks:
			if _on_deck(point,deck,boxes):
				_deck_contacts[actor] = {"id":deck.id,"anchor":deck.pose.affine_inverse()*point,
					"point":point,"session":old.get("transport_session_id")}
				if deck.source.has_method("record_deck"):
					deck.source.record_deck(actor,point,old.get("transport_session_id",""))
				break


# Only used when a reset can rebuild solid geometry around a body.
static func clear_of_walls(p: Vector3, height: float, margin := Vector2.ZERO) -> Vector3:
	for center: Vector2 in earth_walls:
		var radius: float = earth_wall_radius.get(center,6.0)
		if Vector2(p.x,p.z).distance_to(center) > maxf(10.0,radius*1.5):
			continue
		for box: AABB in earth_walls[center]:
			if p.y + height <= box.position.y or p.y >= box.end.y:
				continue
			if p.x > box.position.x-margin.x and p.x < box.end.x+margin.x and p.z > box.position.z-margin.y and p.z < box.end.z+margin.y:
				return Vector3(center.x,0.0,center.y+radius)
	return p


static func slide_walls(before: Vector3, pos: Vector3) -> Vector3:
	for center: Vector2 in earth_walls:
		var radius: float = earth_wall_radius.get(center,6.0)
		if absf(pos.x - center.x) > radius or absf(pos.z - center.y) > radius:
			continue
		pos = _slide_boxes(before,pos,earth_walls[center])
	return slide_items(before, pos)


static func slide_items(before: Vector3, pos: Vector3) -> Vector3:
	if earth_floor != null and "item_obstacles" in earth_floor:
		pos = _slide_boxes(before,pos,earth_floor.item_obstacles)
	if earth_floor != null and "timber_obstacles" in earth_floor:
		pos = _slide_boxes(before,pos,earth_floor.timber_obstacles)
	return pos


static func _slide_boxes(before: Vector3, pos: Vector3, boxes: Array) -> Vector3:
	for box: AABB in boxes:
		# Regional workers supply planar travel before voxel projection.
		# At depth their provisional y=0 must not collide with a wall above.
		var feet := before.y if before.y < -CONTACT_M else pos.y
		if feet + 1.78 <= box.position.y or feet + 0.24 >= box.end.y:
			continue
		if before.z > box.position.z and before.z < box.end.z:
			if before.x <= box.position.x and pos.x > box.position.x:
				pos.x = box.position.x
			elif before.x >= box.end.x and pos.x < box.end.x:
				pos.x = box.end.x
		if pos.x > box.position.x and pos.x < box.end.x:
			if before.z <= box.position.z and pos.z > box.position.z:
				pos.z = box.position.z
			elif before.z >= box.end.z and pos.z < box.end.z:
				pos.z = box.end.z
	return pos


const InputSequence = preload("res://scripts/network/simulation/input_sequence.gd")
const StateCodec = preload("res://scripts/runtime/listen_host/playable_state_codec.gd")
const SCHEMA := "planet_simulator.player_movement_service.v1"
const MAX_MOVEMENT_DELTA_SECONDS := 0.25
const MAX_PLAYER_SPEED_MPS := 250.0
const MOVEMENT_DISTANCE_ALLOWANCE_M := 2.0
const PLAYGROUND_WALK_SPEED_MPS := 6.0
const PLAYGROUND_RUN_SPEED_MPS := 12.0
const PLAYGROUND_GRAVITY_MPS2 := 1.62
# Vertical displacement is relative to the local Earth surface on both prediction and authority.
var _gravity_mps2 := 9.80665 if OS.get_environment("DWS_EARTH_MVP") == "1" else PLAYGROUND_GRAVITY_MPS2
const PLAYGROUND_JUMP_SPEED_MPS := 3.6
const PLAYGROUND_GROUND_HEIGHT_M := 0.0
const PLAYGROUND_GROUND_EPSILON_M := 0.05
const MAX_LOOK_PITCH_RAD := 1.45
# Trigonometric cardinal directions can leave sub-picometer residuals (for
# example cos(PI/2)). Godot 4.7.1.double JSON can alternate between two
# decimal spellings for some of those values across parse/stringify cycles,
# which makes an otherwise valid ProtocolFrame fail its payload checksum.
# Canonical authoritative movement never needs precision at this scale.
const NUMERICAL_ZERO_EPSILON := 1.0e-12

func apply_delta(record: Dictionary, input_sequence: int, delta_x: float, delta_z: float) -> Dictionary:
	if not _is_new_input_sequence(input_sequence, int(record.get("last_input_sequence", 0))):
		return _failure("STALE_OR_DUPLICATE_INPUT_SEQUENCE")
	if is_nan(delta_x) or is_inf(delta_x) or is_nan(delta_z) or is_inf(delta_z) or absf(delta_x) > 10.0 or absf(delta_z) > 10.0:
		return _failure("INVALID_MOVEMENT_DELTA")
	var next := record.duplicate(true)
	var position: Dictionary = next.get("position", {}).duplicate(true)
	position["x"] = float(position.get("x", 0.0)) + delta_x
	position["z"] = float(position.get("z", 0.0)) + delta_z
	next["position"] = position
	next["velocity"] = {"x": delta_x, "y": 0.0, "z": delta_z}
	if absf(delta_x) + absf(delta_z) > 0.000001:
		next["orientation_yaw"] = atan2(delta_x, delta_z)
	next["last_input_sequence"] = input_sequence
	next["state_revision"] = int(next.get("state_revision", 0)) + 1
	return _success({"player": next})

func apply_movement_intent(record: Dictionary, input_sequence: int, payload: Dictionary) -> Dictionary:
	if not _is_new_input_sequence(input_sequence, int(record.get("last_input_sequence", 0))):
		return _failure("STALE_OR_DUPLICATE_INPUT_SEQUENCE")
	var delta_seconds: float = float(payload.get("delta_seconds", 0.0))
	return _apply_movement(record, input_sequence, payload, delta_seconds, true)

func apply_fixed_tick(
	record: Dictionary,
	input_sequence: int,
	payload: Dictionary,
	fixed_delta_seconds: float
) -> Dictionary:
	var last_sequence: int = int(record.get("last_input_sequence", 0))
	if not InputSequence.is_valid(input_sequence):
		return _failure("STALE_INPUT_SEQUENCE")
	if input_sequence != last_sequence and not InputSequence.is_newer(input_sequence, last_sequence):
		return _failure("STALE_INPUT_SEQUENCE")
	if not is_equal_approx(fixed_delta_seconds, 1.0 / 60.0):
		return _failure("INVALID_FIXED_TICK_DELTA")
	return _apply_movement(record, input_sequence, payload, fixed_delta_seconds, false)

func _apply_movement(
	record: Dictionary,
	input_sequence: int,
	payload: Dictionary,
	delta_seconds: float,
	require_new_sequence: bool
) -> Dictionary:
	var move_x := _canonical_zero(float(payload.get("move_x", 0.0)))
	var move_z := _canonical_zero(float(payload.get("move_z", 0.0)))
	var look_yaw := _canonical_zero(float(payload.get("look_yaw", 0.0)))
	var look_pitch := _canonical_zero(float(payload.get("look_pitch", 0.0)))
	if (
		delta_seconds <= 0.0
		or delta_seconds > MAX_MOVEMENT_DELTA_SECONDS
		or not _finite(delta_seconds)
		or not _finite(move_x)
		or not _finite(move_z)
		or not _finite(look_yaw)
		or not _finite(look_pitch)
	):
		return _failure("INVALID_MOVEMENT_INTENT")
	var input_vector := Vector2(move_x, move_z)
	if input_vector.length() > 1.0001:
		return _failure("MOVEMENT_INTENT_OUT_OF_RANGE")
	if absf(look_yaw) > PI or absf(look_pitch) > MAX_LOOK_PITCH_RAD:
		return _failure("MOVEMENT_LOOK_OUT_OF_RANGE")
	if typeof(payload.get("jump_pressed")) != TYPE_BOOL or typeof(payload.get("sprint")) != TYPE_BOOL:
		return _failure("INVALID_MOVEMENT_INTENT_FLAGS")
	if require_new_sequence and not _is_new_input_sequence(
		input_sequence, int(record.get("last_input_sequence", 0))
	):
		return _failure("STALE_OR_DUPLICATE_INPUT_SEQUENCE")

	var next := record.duplicate(true)
	var position_value: Dictionary = Dictionary(next.get("position", {}))
	var velocity_value: Dictionary = Dictionary(next.get("velocity", {}))
	var position := Vector3(
		_canonical_zero(float(position_value.get("x", 0.0))),
		_canonical_zero(float(position_value.get("y", PLAYGROUND_GROUND_HEIGHT_M))),
		_canonical_zero(float(position_value.get("z", 0.0)))
	)
	var velocity := Vector3(
		_canonical_zero(float(velocity_value.get("x", 0.0))),
		_canonical_zero(float(velocity_value.get("y", 0.0))),
		_canonical_zero(float(velocity_value.get("z", 0.0)))
	)
	var previous_position: Vector3 = position
	var previous_velocity: Vector3 = velocity
	var previous_yaw: float = float(next.get("orientation_yaw", 0.0))
	var previous_sequence: int = int(next.get("last_input_sequence", 0))
	var basis := Basis(Vector3.UP, look_yaw)
	var right := basis.x.normalized()
	var forward := (-basis.z).normalized()
	var direction := right * move_x + forward * move_z
	if direction.length_squared() > 1.0:
		direction = direction.normalized()
	# Remove meaningless trigonometric residue before it becomes canonical state.
	# Keep this at the movement boundary rather than weakening transport checksums.
	direction.x = _canonical_zero(direction.x)
	direction.z = _canonical_zero(direction.z)
	var speed := PLAYGROUND_RUN_SPEED_MPS if bool(payload.get("sprint", false)) else PLAYGROUND_WALK_SPEED_MPS
	velocity.x = _canonical_zero(direction.x * speed)
	velocity.z = _canonical_zero(direction.z * speed)
	var grounded := position.y <= PLAYGROUND_GROUND_HEIGHT_M + PLAYGROUND_GROUND_EPSILON_M and velocity.y <= 0.0
	if grounded:
		position.y = PLAYGROUND_GROUND_HEIGHT_M
		velocity.y = (EARTH_JUMP_SPEED_MPS if earth_floor != null and not (moon_floor != null and MoonSite.contains(position.x)) else PLAYGROUND_JUMP_SPEED_MPS) if bool(payload.get("jump_pressed", false)) else 0.0
	else:
		velocity.y -= _gravity_mps2 * delta_seconds
	position += velocity * delta_seconds
	if not earth_walls.is_empty() or earth_floor != null:
		var allowed := slide_items(previous_position, position) if earth_floor != null else slide_walls(previous_position, position)
		if position.x != allowed.x:
			velocity.x = 0
		if position.z != allowed.z:
			velocity.z = 0
		position = allowed
	if position.y < PLAYGROUND_GROUND_HEIGHT_M:
		position.y = PLAYGROUND_GROUND_HEIGHT_M
		velocity.y = 0.0

	next["position"] = {"x": position.x, "y": position.y, "z": position.z}
	next["velocity"] = {"x": velocity.x, "y": velocity.y, "z": velocity.z}
	if earth_floor != null:
		project_excavation(record, next, payload, delta_seconds)
		position = Vector3(next.position.x, next.position.y, next.position.z)
		velocity = Vector3(next.velocity.x, next.velocity.y, next.velocity.z)
	next["orientation_yaw"] = look_yaw
	next["last_input_sequence"] = input_sequence
	var changed: bool = (
		(position != previous_position if earth_floor != null else not position.is_equal_approx(previous_position))
		or not velocity.is_equal_approx(previous_velocity)
		or not is_equal_approx(look_yaw, previous_yaw)
		or int(next.get("last_input_sequence", 0)) != previous_sequence
	)
	if changed:
		next["state_revision"] = int(next.get("state_revision", 0)) + 1
	return _success({
		"player": next,
		"changed": changed,
		"server_simulation": {
			"delta_seconds": delta_seconds,
			"look_pitch": look_pitch,
			"grounded": is_zero_approx(velocity.y) if earth_floor != null else position.y <= PLAYGROUND_GROUND_HEIGHT_M + PLAYGROUND_GROUND_EPSILON_M,
			"fixed_tick": not require_new_sequence,
		},
	})

func apply_authoritative_state(previous_state: Dictionary, candidate_state: Dictionary, delta_seconds: float) -> Dictionary:
	if delta_seconds <= 0.0 or delta_seconds > MAX_MOVEMENT_DELTA_SECONDS or is_nan(delta_seconds) or is_inf(delta_seconds):
		return _failure("INVALID_MOVEMENT_DELTA")
	var validation := StateCodec.validate_player_state(candidate_state)
	if not bool(validation.get("success", false)):
		return _failure(String(validation.get("error_code", "INVALID_PLAYER_STATE")))
	var candidate := StateCodec.normalize_player_state(candidate_state)
	if not _is_new_input_sequence(
		int(candidate.get("last_input_sequence", 0)),
		int(previous_state.get("last_input_sequence", 0))
	):
		return _failure("DUPLICATE_INPUT_SEQUENCE")
	var velocity := StateCodec.player_velocity(candidate)
	if velocity.length() > MAX_PLAYER_SPEED_MPS:
		return _failure("PLAYER_SPEED_LIMIT_EXCEEDED")
	var maximum_displacement := MAX_PLAYER_SPEED_MPS * delta_seconds + MOVEMENT_DISTANCE_ALLOWANCE_M
	if StateCodec.player_position(candidate).distance_to(StateCodec.player_position(previous_state)) > maximum_displacement:
		return _failure("PLAYER_MOVEMENT_LIMIT_EXCEEDED")
	if StateCodec.player_interaction_position(candidate).distance_to(StateCodec.player_interaction_position(previous_state)) > maximum_displacement:
		return _failure("PLAYER_MOVEMENT_LIMIT_EXCEEDED")
	return _success({"player_state": candidate})

func get_report() -> Dictionary:
	return {
		"schema": SCHEMA,
		"playground_authority": "SERVER_SIMULATED_INPUT_INTENT",
		"walk_speed_mps": PLAYGROUND_WALK_SPEED_MPS,
		"run_speed_mps": PLAYGROUND_RUN_SPEED_MPS,
		"gravity_mps2": _gravity_mps2,
		"jump_speed_mps": EARTH_JUMP_SPEED_MPS if earth_floor != null else PLAYGROUND_JUMP_SPEED_MPS,
	}

func _is_new_input_sequence(candidate: int, reference: int) -> bool:
	return InputSequence.is_valid(candidate) and InputSequence.is_newer(candidate, reference)

func _canonical_zero(value: float) -> float:
	return 0.0 if absf(value) < NUMERICAL_ZERO_EPSILON else value


func _finite(value: float) -> bool:
	return not is_nan(value) and not is_inf(value)

func _success(details: Dictionary = {}) -> Dictionary:
	return {"success": true, "error_code": "", "details": details.duplicate(true)}

func _failure(error_code: String) -> Dictionary:
	return {"success": false, "error_code": error_code, "details": {}}
