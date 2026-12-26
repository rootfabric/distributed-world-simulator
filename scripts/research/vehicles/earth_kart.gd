extends "kart.gd"
## Tangent-plane drive at 60 Hz. The owner and the M3 validator run identical
## steps on the compiled power graph. No client integrates remote chassis forces.
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Excavation = preload("res://scripts/world/earth/earth_excavation.gd")
const RegionalTerrain = preload("res://scripts/world/earth/earth_regional_terrain.gd")
const Road = preload("earth_road.gd")
const DT := 1.0/60
const START := {"x":Road.SOLO_X,"z":4.0,"h":-PI/2,"s":0.0,"r":0.0,"spin":0.0,"q":1440000.0,"w":0.0,"side":0.0,"lock":0,"lift":0.0,"pitch":0.0,"bank":0.0,"fall":0.0}
const STOP := 9
const ID := "earth/buggy/1"
const Sockets = preload("earth_sockets.gd")
var mounted_view: Node3D
var mounts := {}
var missing := {}
var grid_owner := ""
var grid_name := ""
var grid_enabled := true
var grid_revision := 0
var vehicle := ID
var state := START.duplicate()
var impacts := []
var origins := {}
var settled := {}
var anchors := {}
var steps := 0
var stops := 0
var last_obstacle := {}
var drawn := {}


func configure(slot: int) -> void:
	vehicle = "earth/buggy/%d"%(slot+1)
	state.merge(Road.spawn(slot),true)
	paint = "11bde1" if slot==1 else SUN


func _ready() -> void:
	super._ready()
	_refresh_parts()
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_pin()
	show_state(state)


func passenger_seat() -> Transform3D:
	for part in mounts.values():
		if part.kind == "seat":
			# The humanoid anchor is at hip height, 11 cm above the cushion,
			# matching SEAT (0.77) over the driver seat top (0.66).
			var offset: Vector3 = Vector3.UP * (Sockets.CUSHION_Y + .11 - part.size.y*.5)
			return Transform3D(Basis(Vector3.UP,int(part.turn)*PI*.5),part.at + offset)
	return Transform3D.IDENTITY


func has_passenger_seat() -> bool:
	return passenger_seat() != Transform3D.IDENTITY


# Distances are measured in the chassis tangent frame, including the
# actual displacement of a player-installed seat. Keep Moon rejection
# and the original 2.35 m driver reach around the chassis.
const DRIVER_REACH := 2.35
const PASSENGER_REACH := 2.8


func boarding_distance(pos: Dictionary, motion: Dictionary, extra: bool) -> float:
	if pos.is_empty() or pos.y < motion.get("lift",0.0)-.45:
		return INF
	var center := Road.distance(pos,motion)
	if not extra:
		if not driver_seat():
			return INF
		return center if pos.y <= motion.get("lift",0.0)+SEAT.y+1.0 else INF
	if center > Sockets.HALF_EXTENT * 1.5 + PASSENGER_REACH:
		return INF
	var seat := passenger_seat()
	if seat == Transform3D.IDENTITY:
		return INF
	var delta := Road.offset(motion,pos)
	var cushion := pose(motion)*seat.origin
	var gap := cushion.y - clampf(cushion.y,pos.y,pos.y+1.6)
	if absf(gap) > 1.0:
		return INF
	return Vector3(delta.x-(cushion.x-motion.x),gap,delta.y-(cushion.z-motion.z)).length()


func can_board(pos: Dictionary, motion: Dictionary, extra: bool) -> bool:
	return boarding_distance(pos,motion,extra) <= (PASSENGER_REACH if extra else DRIVER_REACH)


func refresh_mounts() -> void:
	if main != null:
		main.mass = driving_mass()
	if mounted_view != null:
		mounted_view.free()
		mounted_view = null
	if mounts.is_empty() or not is_inside_tree():
		return
	mounted_view = Node3D.new()
	add_child(mounted_view)
	mounted_view.transform = pose(drawn if not drawn.is_empty() else state)
	for part in mounts.values():
		Sockets.draw(mounted_view,part)


func _pin() -> void:
	set_physics_process(false)
	for b in bodies.values():
		b.freeze = true
		b.collision_layer = 0
		b.collision_mask = 0
		b.linear_velocity = Vector3.ZERO
		b.angular_velocity = Vector3.ZERO


static func pose(s: Dictionary) -> Transform3D:
	var axes := Basis(Vector3.UP,s.h) * Basis(Vector3.BACK,s.get("pitch",0.0)) * Basis(Vector3.LEFT,s.get("bank",0.0))
	return Transform3D(axes,Vector3(s.x,s.get("lift",0.0),s.z))


func part_installed(key: String) -> bool:
	return model.ids.has(key) and model.owner[model.ids[key]] == 0 and not missing.has(Sockets.module_key(key))


func driver_seat() -> bool:
	return part_installed("seat") and part_installed("back")


func _use_box(id: int) -> bool:
	return not missing.has(Sockets.module_key(model.parts[id].key))


func _refresh_parts() -> void:
	for id in forms:
		var present := _use_box(id)
		forms[id].disabled = not present
		skins[id].visible = present
	if main != null:
		main.mass = driving_mass()


func apply_modules(removed: Dictionary, charge: float) -> void:
	var restored := missing.has("battery") and not removed.has("battery")
	missing = removed.duplicate()
	if missing.has("battery"):
		state.q = 0.0
	elif restored and charge >= 0.0:
		state.q = clampf(charge,0.0,Model.PACK_J)
	model.stores[model.battery].joules = state.q
	model.running = false
	model.missing = missing
	model._power()
	state.w = 0.0
	_ground_key.clear()
	_refresh_parts()


func usable() -> bool:
	if not driver_seat() or not part_installed("column") or not part_installed("battery"):
		return false
	if model.wheels_live.size() < 3 or model.pack_failed:
		return false
	for wheel in model.wheels_live:
		var motor: int = model.axle[wheel]
		if part_installed(model.parts[motor].key) and not model.failed_motors.has(motor):
			return true
	return false


func driving_mass() -> float:
	var kg: float = model.groups[0].kg
	if missing:
		for id in model.groups[0].ids:
			if not _use_box(id):
				kg -= model.parts[id].kg
	for mounted in mounts.values():
		kg += mounted.kg
	return kg


# The map already supplies natural elevation. Probe only the displacement
# from that surface, in the same edited field as the walking controller.
var _ground_key := []
var _ground_plane := Vector3.ZERO


func _wheel_height(soil, s: Dictionary, hub: Vector3) -> float:
	var site := {"x":s.x,"z":s.z,"h":s.h}
	Road.move(site,Vector2(hub.x,hub.z).rotated(-s.h))
	var top: Vector3 = soil.map.point(site.x,0.0,site.z)
	if not soil.near(top) or soil.distance(top) < .001:
		return 0.0
	var up: Vector3 = soil.map.basis(site.x,site.z).y
	var depth := 0.0
	# March down the signed distance field to the first solid layer.
	for i in 48:
		var gap: float = soil.distance(top-up*depth)
		if gap <= .001:
			break
		depth += clampf(gap,.005,.5)
	return -snappedf(depth,.001)


func _support_plane(s: Dictionary) -> Vector3:
	var soil = Movement.earth_floor
	if not soil is Excavation or soil.field.cuts.is_empty():
		_ground_key.clear()
		return Vector3.ZERO
	var key := [soil.get_instance_id(),soil.revision,s.x,s.z,s.h,model.wheels_live.size()]
	if key == _ground_key:
		return _ground_plane
	_ground_key = key
	var levels := PackedFloat64Array([-INF,-INF,-INF,-INF])
	var half_length := .87
	var half_width := .88
	for wheel in model.wheels_live:
		var hub: Vector3 = model.parts[wheel].at
		var index := (2 if hub.x>0 else 0)+(1 if hub.z>0 else 0)
		levels[index] = _wheel_height(soil,s,hub)
		half_length = absf(hub.x)
		half_width = absf(hub.z)
	# A detached wheel contributes no support. With less than three
	# wheels fall back to a central chassis probe for the wreck.
	if model.wheels_live.size() < 3:
		_ground_plane = Vector3(0,_wheel_height(soil,s,Vector3.ZERO),0)
		return _ground_plane
	# The higher diagonal supports the centre. If just one wheel loses
	# contact, the other three can still hold the chassis level.
	var y := maxf(levels[0]+levels[3],levels[1]+levels[2])*.5
	var a := clampf(0.0,levels[3]-y,y-levels[0])
	var b := clampf(0.0,levels[2]-y,y-levels[1])
	var pitch := clampf(atan2(a+b,2*half_length),-.85,.85)
	var bank := clampf(atan2(a-b,2*half_width),-.85,.85)
	_ground_plane = Vector3(pitch,y,bank)
	return _ground_plane


func settle_ground(s: Dictionary) -> bool:
	var target := _support_plane(s)
	var old := Vector3(s.get("pitch",0.0),s.get("lift",0.0),s.get("bank",0.0))
	var fall: float = s.get("fall",0.0)
	if old == target and fall == 0:
		return false
	fall += 9.81*DT
	s.lift = maxf(target.y,old.y-fall*DT)
	s.fall = fall if s.lift > target.y else 0.0
	s.pitch = move_toward(old.x,target.x,DT*2.6)
	s.bank = move_toward(old.z,target.z,DT*2.6)
	return true


func step(code: int) -> void:
	# The mechanical brake remains available even when the pack is isolated.
	if code != STOP and (not grid_enabled or not usable()):
		code = 4
	if state.lock>0:
		state.lock -= 1
		code = 4
	var gas := code%3-1 if code!=STOP else 0
	var turn := code/3-1 if code!=STOP else 0
	var s := state
	var enabled: bool = gas!=0 and s.q>0.01
	model.stores[model.battery].joules = s.q
	model.throttle(enabled)
	if not enabled and s.s==0 and s.side==0 and turn==0 and s.r==0:
		s.w = 0.0
		settle_ground(s)
		return
	steps += 1
	s.r = move_toward(s.r,turn,DT*3.6)
	var thrust := 0.0
	var grip := 0.0
	var rolling := 0.0
	var steering_axle := false
	var ratio := minf(1,s.q/maxf(.001,model.watts*DT))
	for wheel in model.wheels_live:
		var live: bool = model.layers.records[wheel].pressure>0
		var factor := 1.0 if live else .32
		grip += factor*.25
		rolling += 11 if live else 94
		var shaft := model.shaft_w(model.axle[wheel])*ratio
		thrust += factor*minf(890,shaft/maxf(1,absf(s.s)))
		if model.parts[wheel].at.x>0:
			steering_axle = true
	s.w = model.watts*ratio
	s.q = maxf(0,s.q-s.w*DT)
	model.stores[model.battery].joules = s.q
	var mass := driving_mass()
	var slope := sin(float(s.get("pitch",0.0)))
	var accel := clampf(gas*thrust/mass-9.81*slope,-9.81*grip,9.81*grip)
	s.s = clampf(s.s+accel*DT,-7,14)
	s.s = move_toward(s.s,0,DT*(9.0*grip if code==STOP else .18+absf(s.s)*rolling/mass))
	var angle: float = s.r*.48/(1+absf(s.s)*.065) if steering_axle else 0.0
	var heading := wrapf(s.h+s.s*tan(angle)*DT*grip/1.74,-PI,PI)
	var d: float = s.s*DT
	s.side = move_toward(s.side,0,DT*6.5*grip)
	var next := s.duplicate()
	next.h = heading
	Road.move(next,velocity(next)*DT)
	settle_ground(next)
	if next.get("lift",0.0)-s.get("lift",0.0) > .20 or blocked(next):
		settle_ground(s)
		if stops == 0:
			print("[kart] contact ",vehicle," ",last_obstacle)
		s.s = 0.0
		s.side = 0.0
		stops += 1
		return
	for field in ["lift","pitch","bank","fall"]:
		s[field] = next.get(field,0.0)
	s.x = next.x
	s.z = next.z
	s.h = next.h
	s.spin = wrapf(s.spin-d/Model.RADIUS,-PI,PI)


# Movement boxes are expanded for a walking player's centre. Use the
# unpadded XZ area against the still attached parts of the compiled chassis.
# Same local part bounds as _hits. Detached groups keep their original
# tangent frame. Client rendering has already rebased the visible bodies,
# so use their received poses rather than the render transforms there.
func append_walking_boxes(motion: Dictionary, query: AABB, boxes: Array[AABB], replica: bool) -> int:
	var chassis_end := boxes.size()
	var groups := bodies.keys()
	groups.sort()
	for uid in groups:
		var at: Transform3D
		if uid == 0:
			at = pose(motion)
		else:
			if replica and not settled.has(uid):
				continue
			var body: Transform3D = settled[uid] if replica else bodies[uid].transform
			at = body.translated_local(-model.groups[uid].center)
		# A diagonal build can extend beyond the stock chassis.
		var radius := 5.0 if uid == 0 and not mounts.is_empty() else 2.5
		if not query.intersects(AABB(at.origin-Vector3.ONE*radius,Vector3.ONE*radius*2)):
			continue
		if uid == 0:
			for part in mounts.values():
				var mounted := Movement.walking_box(at * AABB(part.at-part.size*.5,part.size))
				if mounted.intersects(query):
					boxes.append(mounted)
		for id in model.groups[uid].ids:
			if not _use_box(id):
				continue
			var part: Dictionary = model.parts[id]
			var box := Movement.walking_box(at * AABB(part.center - part.size*.5, part.size))
			if box.intersects(query):
				boxes.append(box)
		if uid == 0:
			chassis_end = boxes.size()
	return chassis_end


func blocked(next: Dictionary) -> bool:
	var at := pose(next)
	var query := at*AABB(Vector3(-2,0,-2),Vector3(4,1.65,4))
	for part in mounts.values():
		query = query.merge(at * AABB(part.at-part.size*.5,part.size))
	if _hits(at,query,Movement.nearby_solids(query),"wall"):
		return true
	var soil = Movement.earth_floor
	if soil == null:
		return false
	if _hits(at,query,soil.timber_obstacles,"timber"):
		return true
	# The regional worker already resolves finite-mass vehicle/item contacts.
	# Treating walking AABBs as walls as well pins a wheel on a dropped tool.
	if soil is RegionalTerrain and soil.rigid_items:
		return false
	return _hits(at,query,soil.item_obstacles,"item")


func _hits(at: Transform3D, query: AABB, boxes: Array, kind: String) -> bool:
	for box: AABB in boxes:
		if not query.intersects(box):
			continue
		var solid := Movement.solid_box(box)
		var local := at.affine_inverse() * solid
		for mounted in mounts.values():
			var shape := AABB(mounted.at-mounted.size*.5,mounted.size)
			if local.intersects(shape) and solid.intersects(at * shape):
				last_obstacle = {"kind":kind,"part":mounted.id,"center":pack(solid.get_center()),"size":pack(solid.size)}
				return true
		for id in model.groups[0].ids:
			if not _use_box(id):
				continue
			var part: Dictionary = model.parts[id]
			var bounds := AABB(part.center - part.size*.5,part.size)
			# Both sets of axes are required for a rotated box on the tangent plane.
			if local.intersects(bounds) and solid.intersects(at * bounds):
				last_obstacle = {"kind":kind,"part":part.key,"center":pack(solid.get_center()),"size":pack(solid.size)}
				return true
	return false


static func velocity(s: Dictionary) -> Vector2:
	return Vector2(s.s,s.side).rotated(-s.h)


func show_state(s: Dictionary) -> void:
	model.stores[model.battery].joules = s.q
	if drawn==s:
		return
	drawn = s.duplicate()
	if mounted_view != null:
		mounted_view.transform = pose(s)
	main.transform = pose(s).translated_local(model.groups[0].center)
	set_helm(s.r)
	for id in model.wheels_live:
		var turn: float = s.r*.48/(1+absf(s.s)*.065) if model.parts[id].at.x>0 else 0.0
		skins[id].basis = Basis(Vector3.UP,turn)*Basis(Vector3.BACK,s.spin)


static func unpack(v: Array) -> Vector3:
	return Vector3(v[0],v[1],v[2])


static func pack(v: Vector3) -> Array:
	return [v.x,v.y,v.z]


func fracture(hit: Dictionary) -> void:
	var prior := model.owner.duplicate()
	var previous := bodies.keys()
	var id: int = hit.i
	var point := unpack(hit.p)
	var h := {"id":id,"point":point,"normal":unpack(hit.n),"rubber":hit.t,
		"world":pose(state)*point}
	impact(h,pose(state).basis*h.normal,hit.j,1.0)
	for uid in bodies:
		if uid!=0 and uid not in previous:
			origins[uid] = origins.get(prior[id],hit.get("origin",[state.x,state.z]))
	impacts.append(hit)
	_refresh_parts()
	drawn.clear()
	_pin()
	# Loose parts have server-sampled poses. Keep the intact main frame rigid.
	for wheel in model.wheels:
		if prior[wheel]==0 and model.owner[wheel]!=0:
			skins[wheel].basis = Basis.IDENTITY
	show_state(state)


func loose() -> Array:
	var rows := []
	for uid in bodies:
		if uid!=0:
			var b: RigidBody3D = bodies[uid]
			rows.append([uid,pack(b.position),pack(b.rotation)])
	return rows


func show_loose(rows: Array) -> void:
	for row in rows:
		if bodies.has(int(row[0])):
			var b: RigidBody3D = bodies[int(row[0])]
			b.position = unpack(row[1])
			b.rotation = unpack(row[2])
			settled[int(row[0])] = b.transform


# Each detached group stays in its original surface frame. Moving the main
# chassis up a slope or over the longitude cut must not drag these fragments.
func locate_loose(map,plane: Transform3D,temporary := false) -> Dictionary:
	var restore := {}
	for uid in bodies:
		if uid==0 or not origins.has(uid):
			continue
		if not anchors.has(uid):
			var site := {"x":origins[uid][0],"z":origins[uid][1]}
			anchors[uid] = Road.surface(map,site).translated_local(-Vector3(site.x,0,site.z))
		var b: RigidBody3D = bodies[uid]
		if temporary:
			restore[uid] = b.transform
		b.transform = plane.affine_inverse()*anchors[uid]*settled.get(uid,b.transform)
	return restore


# V2 can serialise a payload multiple times. Keep moving records on an
# integer lattice so minuscule angular and lateral velocities are stable.
const FIELDS := ["x","z","h","s","side","r","spin","q","w","lock","lift","pitch","bank","fall"]
const SCALE := [1e7,1e7,1e11,1e7,1e7,1e7,1e7,1e4,1e4,1.0,1e5,1e6,1e6,1e5]


static func encode_motion(s: Dictionary,count := 14) -> Array:
	var out := []
	for i in count:
		out.append(roundi(s.get(FIELDS[i],0.0)*SCALE[i]))
	return out


static func decode_motion(data: Array) -> Dictionary:
	var out := {}
	for i in data.size():
		out[FIELDS[i]] = data[i]/SCALE[i]
	return out
