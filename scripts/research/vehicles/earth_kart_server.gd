extends Node3D
## M3 owns the seat, damage journal and the admitted transform. The driver
## sends poses with overlapping input history, not one RPC per steering event.
const Rig = preload("earth_kart.gd")
const Check = preload("res://scripts/world/earth/earth_teleport.gd")
var rig := Rig.new()
var host
var regions
var pool
var queue := []
var crash := {}
var driver := ""
var passenger := ""
var passenger_session := ""
var passenger_peer := ""
var session := ""
var epoch := 1
var seq := 0
var serial := 0
var tick := 0
var expires := 0
var last_drive := 0
var credit := 12
var region := "A"
var crossings := 0
var rejects := 0
var corrections := 0
var exits := {}
var flying := {}
var landed := 0
var dirty := false
var last_note := {}

# Standing riders stay pedestrians. Only the server's walking contact can
# create a support; a seat grant, jump, exit or new session invalidates it.
var deck_local := {}
var deck_session := {}
var _contact_step := {}


func record_deck(actor: String, point: Vector3, sid: String) -> void:
	if not actor.is_empty() and not occupant(actor):
		_contact_step[actor] = {"point":point,"session":sid}


func set_deck(actor: String, sid: String, offset: Variant) -> void:
	if offset == null or occupant(actor) or exits.has(actor):
		if deck_local.erase(actor):
			dirty = true
		deck_session.erase(actor)
		return
	if not deck_local.has(actor):
		dirty = true
	deck_session[actor] = sid
	deck_local[actor] = offset


func deck_snapshot() -> Dictionary:
	var riders := {}
	for actor in deck_local:
		var q: Vector3 = deck_local[actor]
		riders[actor] = [q.x,q.y,q.z]
	return riders

func _enter_tree() -> void:
	Rig.Movement.earth_vehicles[self] = true


func _exit_tree() -> void:
	Rig.Movement.earth_vehicles.erase(self)


func append_walking_boxes(query: AABB, boxes: Array[AABB], actor: String) -> int:
	if not occupant(actor):
		return rig.append_walking_boxes(rig.state, query, boxes, false)
	return boxes.size()


func start(server) -> void:
	host = server
	regions = host.get("earth_regions") if host != null else null
	add_child(rig)
	rig.name = "EarthBuggy"


func driving(sid: String) -> bool:
	return sid != "" and sid in [session, passenger_session]


func occupant(who: String) -> bool:
	return who != "" and who in [driver, passenger]


func _release_passenger(reason: String, place: Variant = null) -> void:
	if passenger.is_empty():
		return
	if place != null:
		exits[passenger] = {"at":place, "velocity":Rig.velocity(rig.state) if reason == "leave" else Vector2.ZERO,
			"session":passenger_session, "until":tick+120}
	print("[kart] passenger release ",passenger," ",reason)
	passenger = ""
	passenger_session = ""
	passenger_peer = ""
	dirty = true


func _note(peer: String,reason: String) -> void:
	rejects += 1
	if tick>=last_note.get(peer,0):
		host._send(peer,"KART_NOTE",{"reason":reason,"vehicle":rig.vehicle})
		last_note[peer] = tick+12


func _release(reason: String,place: Variant=null) -> void:
	if place!=null:
		exits[driver] = {"at":place,"velocity":Rig.velocity(rig.state) if reason=="leave" else Vector2.ZERO,"session":session,"until":tick+120}
	print("[kart] release ",driver," ",reason," epoch=",epoch," seq=",seq)
	driver = ""
	session = ""
	epoch += 1
	seq = 0
	queue.clear()
	if reason!="leave":
		rig.state.side = 0.0
		rig.state.lock = 0
		rig.state.s = 0.0
	rig.state.r = 0.0
	rig.state.w = 0.0
	rig.model.throttle(false)
	rig.show_state(rig.state)
	dirty = true


func _exit_point(leaving := "") -> Variant:
	if leaving.is_empty():
		leaving = driver
	for side in [1,-1]:
		var allowed := true
		var at := Vector3.ZERO
		for z in [.94,1.30,1.64]:
			var q := rig.state.duplicate()
			Rig.Road.move(q,Vector2(-.13,side*z).rotated(-q.h))
			at = Vector3(q.x,0,q.z)
			var feet: Vector3 = host._earth_soil.map.point(q.x,.02,q.z)
			var landing = regions.teleport if regions != null and regions.role == "A" else host._spatial_link.teleport
			var place: Dictionary = landing.destination(feet)
			if not place.has("position") or (pool!=null and pool.occupied(self,q)):
				allowed = false
			else:
				at.y = place.position.y
				var soil = host._earth_soil
				for boxes in [soil.timber_obstacles,soil.item_obstacles]:
					for box: AABB in boxes:
						if box.intersects_segment(at, at+Vector3.UP*Rig.Movement.HEAD_M)!=null:
							allowed = false
		# Two leave requests can arrive before either motion is projected.
		# Reserve the first landing even while the player record is at the car.
		var point := {"x":at.x,"z":at.z}
		for pending in exits.values():
			if Rig.Road.distance(point,{"x":pending.at.x,"z":pending.at.z}) < .74:
				allowed = false
		for other in host._peer_to_player.values():
			if other != leaving and Rig.Road.distance(point,host._service.get_player(other).position)<.74:
				allowed = false
		if allowed:
			return at
	return null


func receive(peer: String,sid: String,p: Dictionary) -> void:
	if not host._is_peer_compatible(peer,sid) or host._peer_to_session.get(peer)!=sid or not host._peer_to_player.has(peer):
		return
	var who: String = host._peer_to_player[peer]
	var row: Dictionary = host._service.get_player(who)
	if not row.get("connected",false) or row.transport_session_id!=sid:
		return
	if regions != null and not regions.owns_car(self) and p.type != "KART_SYNC":
		return
	if p.type=="KART_SYNC":
		if tick>=last_note.get(peer,0):
			last_note[peer] = tick+30
			if pool!=null:
				pool.send(peer,true)
			else:
				send(peer,true)
		return
	if p.get("epoch")!=epoch:
		if p.type!="KART_DRIVE":
			_note(peer,"stale")
		return
	if p.type=="KART_ENTER":
		var seat = p.get("seat","driver")
		if seat not in ["driver","passenger"]:
			_note(peer,"unavailable")
			return
		var extra: bool = seat == "passenger"
		if extra and (not rig.has_passenger_seat() or absf(rig.state.s) > .25 or absf(rig.state.side) > .25):
			_note(peer,"park")
			return
		if occupant(who) or (passenger != "" if extra else driver != "") or exits.has(who) or (pool!=null and pool.busy(who)):
			_note(peer,"taken")
			return
		var landing = regions.teleport if regions != null and regions.role == "A" else host._spatial_link.teleport
		if (regions != null and not regions.owns(who)) or (not extra and not rig.driver_seat()) or not host._service.product_mutation_allowed(who) or landing.pending.has(who):
			_note(peer,"unavailable")
			return
		var pos: Dictionary = row.position
		if not rig.can_board(pos,rig.state,extra):
			_note(peer,"far")
			return
		if extra:
			passenger = who
			passenger_session = sid
			passenger_peer = peer
			dirty = true
			print("[kart] passenger grant ",who," ",rig.vehicle)
			return
		driver = who
		epoch += 1
		session = sid
		last_drive = tick
		credit = 12
		# A cold camera can stall while Earth streams the first view. This
		# grace applies only to an immobile seat with no input yet.
		expires = tick+480
		seq = 0
		dirty = true
		print("[kart] grant ",who," epoch=",epoch)
		return
	if who == passenger and sid == passenger_session:
		if p.type != "KART_LEAVE":
			_note(peer,"owner")
		elif not host._service.product_mutation_allowed(who):
			_note(peer,"unavailable")
		else:
			var landing = _exit_point(who)
			if landing == null:
				_note(peer,"blocked")
			else:
				_release_passenger("leave",landing)
		return
	if who!=driver or sid!=session:
		_note(peer,"owner")
		return
	# A handoff can be delayed after commit but before activation.
	if not host._service.product_mutation_allowed(who):
		if p.type=="KART_LEAVE":
			_note(peer,"unavailable")
		return
	if p.type=="KART_LEAVE":
		var at = _exit_point()
		if at==null:
			_note(peer,"blocked")
			return
		_release("leave",at)
		return
	if p.type=="KART_DRIVE":
		_drive(p)


func _drive(p: Dictionary) -> void:
	var codes = p.get("keys")
	if not codes is Array or codes.size()>48 or not Check.valid_integer(p.get("seq"),1,2147483647):
		return
	var end := int(p.seq)
	var accepted := seq+queue.size()
	if end<=accepted or end-seq>48:
		return
	var available := mini(48,credit+tick-last_drive)
	if end-accepted>available or end-accepted>codes.size():
		# Never skip missing controls or grant an unbounded catch-up burst.
		return
	for code in codes:
		if not Check.valid_integer(code,0,Rig.STOP):
			return
	if p.has("pose"):
		if not p.pose is Array or p.pose.size()!=4:
			return
		for value in p.pose:
			if not Check.valid_integer(value,-9007199254740991,9007199254740991):
				return
		p.merge(Rig.decode_motion(p.pose),true)
	for key in ["x","z","h","s"]:
		if typeof(p.get(key)) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(p[key]):
			return
	credit = available-(end-accepted)
	last_drive = tick
	for i in range(codes.size()-(end-accepted),codes.size()):
		if pool!=null:
			queue.append({"code":int(codes[i]),"pose":p if i==codes.size()-1 else {}})
		else:
			rig.step(int(codes[i]))
	if pool!=null:
		return
	seq = end
	expires = tick+150
	check_pose(p)
	rig.show_state(rig.state)


func coasting() -> bool:
	return driver=="" and (rig.state.s!=0 or rig.state.side!=0)


func consume() -> void:
	if not queue or not host._service.product_mutation_allowed(driver):
		return
	var command: Dictionary = queue.pop_front()
	rig.step(command.code)
	seq += 1
	expires = tick+150
	if command.pose:
		check_pose(command.pose)


func check_pose(p: Dictionary) -> void:
	var s := rig.state
	var delta := Vector2(p.x-s.x,p.z-s.z).length()
	if delta<.0000001 and absf(p.s-s.s)<.0001 and absf(p.h-s.h)<.0000001:
		s.x = float(p.x)
		s.z = float(p.z)
		s.h = float(p.h)
	else:
		corrections += 1


# Called after the regional movement worker, before the ordinary SM1
# ownership decision. There is only one player identity and one handoff.
func project(who: String,record: Dictionary,next: Dictionary) -> void:
	var support: Dictionary = _contact_step.get(who,{})
	_contact_step.erase(who)
	var sid: String = record.get("transport_session_id","")
	var offset: Variant = null
	if support.get("session") == sid:
		var feet := Vector3(next.position.x,next.position.y,next.position.z)
		if feet.distance_squared_to(support.point) < .000001:
			offset = Rig.pose(rig.state).affine_inverse() * feet
	set_deck(who,sid,offset)
	var at: Vector3
	var exit_velocity := Vector2.ZERO
	# Region selection uses the same chassis anchor for both riders. Seat
	# offsets belong to the visual rig, not to separate ownership decisions.
	if occupant(who) and record.transport_session_id == (session if who == driver else passenger_session):
		at = Rig.pose(rig.state).origin
		next.orientation_yaw = wrapf(rig.state.h-PI/2,-PI,PI)
	elif exits.has(who) and record.transport_session_id==exits[who].session:
		at = exits[who].at
		exit_velocity = exits[who].velocity
		exits.erase(who)
	else:
		return
	# Player projection needs centimetre/sub-centimetre precision, not
	# tiny trigonometric residuals at the edge of a contact.
	at = at.snapped(Vector3.ONE/4096.0)
	next.position = {"x":at.x,"y":at.y,"z":at.z}
	next.velocity = {"x":exit_velocity.x,"y":0.0,"z":exit_velocity.y}


func regional_row() -> Dictionary:
	var s := rig.state
	return {"id":rig.vehicle,"region":region,"driver":driver,"passenger":passenger,"epoch":epoch,"seq":seq,
		"x":s.x,"z":s.z,"heading":s.h,"speed":s.s,"charge":s.q,
		"revision":rig.impacts.size(),"groups":rig.bodies.size(),"crossings":crossings,"collision":crash.get("id",0)}


func snapshot(base: bool) -> Dictionary:
	serial += 1
	var frame := {"vehicle":rig.vehicle,"serial":serial,"tick":tick,"epoch":epoch,"seq":seq,
		"driver":driver,"passenger":passenger,"deck":deck_snapshot(),"region":region,"crossings":crossings,"motion":rig.state,"crash":crash,
		"damage":rig.impacts.size(),"landed":landed,"loose":rig.loose(),"corrections":corrections,"rejects":rejects}
	if base:
		frame["journal"] = rig.impacts
	return frame


func send(peer: String,base: bool) -> void:
	var frame := snapshot(base)
	if base:
		if not host._send_on_channel(peer,"KART_BASE",frame,host.RealtimeChannelPolicy.RESYNC,"RELIABLE_ORDERED"):
			print("[kart] base not sent ",host._last_error_code)
		elif rig.impacts:
			print("[kart] damage sent ",serial," ",rig.impacts.size())
	else:
		host._send_on_channel(peer,"KART_FRAME",frame,host.RealtimeChannelPolicy.SNAPSHOT,"UNRELIABLE_SEQUENCED")


func advance(now: int) -> void:
	tick = now
	for actor in deck_local.keys():
		var record: Dictionary = host._service.get_player(actor)
		if not record.get("connected",false) or record.get("transport_session_id") != deck_session[actor] or occupant(actor):
			set_deck(actor,"",null)
	if host != null and "_service" in host and host._service != null and host._service.has_method("get_canonical_item_graph_port"):
		var graph = host._service.get_canonical_item_graph_port()
		if graph != null:
			Rig.Sockets.project(rig,graph._mounts)
	if regions != null and not regions.owns_car(self):
		if pool == null and (dirty or tick % 3 == 0):
			for peer in host._peer_to_player:
				send(peer,dirty)
			dirty = false
		return
	if driver == "" and not coasting() and rig.settle_ground(rig.state):
		rig.show_state(rig.state)
		dirty = true
	for who in exits.keys():
		if tick>exits[who].until:
			exits.erase(who)
	if passenger != "":
		if not rig.has_passenger_seat():
			_release_passenger("removed",_exit_point(passenger))
		else:
			var companion: Dictionary = host._service.get_player(passenger)
			if not companion.get("connected",false) or companion.get("transport_session_id") != passenger_session:
				_release_passenger("disconnect")
	if driver!="":
		var row: Dictionary = host._service.get_player(driver)
		if not row.get("connected",false) or row.get("transport_session_id")!=session:
			_release("disconnect")
		elif tick>expires:
			_release("timeout",_exit_point())
		else:
			var seam: Dictionary = host._service.get_product_seam_state(driver)
			var dest := region
			if seam.get("transfer_state")=="ACTIVE":
				match seam.get("region_id"):
					"region/user1/a": dest = "A"
					"region/user1/b": dest = "B"
			if dest!=region:
				region = dest
				crossings += 1
				dirty = true
				print("[kart] handoff ",region," ",driver," epoch=",epoch," seq=",seq)
	if pool == null and coasting():
		rig.step(4)
		rig.show_state(rig.state)
		dirty = not coasting() or dirty
	if not _regional_physics():
		_advance_local_parts()
	if pool!=null:
		return
	if dirty or tick%30==0 or ((driver!="" or coasting() or not deck_local.is_empty() or flying) and tick%3==0):
		for peer in host._peer_to_player:
			send(peer,dirty)
		dirty = false


func _regional_physics() -> bool:
	return regions!=null and regions.items!=null and regions.items.physics!=null


func _advance_local_parts() -> void:
	for uid in flying.keys():
		var part: RigidBody3D = rig.bodies[uid]
		var job: Dictionary = flying[uid]
		job.v.y -= 9.81*Rig.DT
		part.position += job.v*Rig.DT
		part.rotate_y(2.0*Rig.DT)
		if part.position.y<=job.floor and job.v.y<0:
			part.position.y = job.floor
			flying.erase(uid)
			landed += 1
			dirty = true


func trace(start: Vector3,ray: Vector3,reach: float) -> Dictionary:
	if rig.impacts.size()>=64:
		return {}
	var at := Rig.Road.surface(host._earth_soil.map,rig.state)
	var origin := Vector3(rig.state.x,0,rig.state.z)
	var local := at.affine_inverse()*start+origin
	var aim := at.basis.inverse()*ray
	var plane := at.translated_local(-origin)
	var restore := rig.locate_loose(host._earth_soil.map,plane,true)
	var h := rig.pick(local,aim,reach)
	for uid in restore:
		rig.bodies[uid].transform = restore[uid]
	if h:
		h["distance"] = local.distance_to(h.world)
		h["aim"] = aim
	return h


func hit(start: Vector3,ray: Vector3,reach: float,joules: float) -> Dictionary:
	var h := trace(start,ray,reach)
	return apply_shot(h,start,ray,joules) if h else {}


func apply_shot(h: Dictionary,start: Vector3,ray: Vector3,joules: float) -> Dictionary:
	if regions != null and not regions.owns_car(self):
		if not regions.send_hit(self,h,joules):
			return {}
	else:
		break_part(h.id,h.point,h.normal,h.rubber,joules,h.aim)
	return {"target":"kart","part":h.id,"point":start+ray*h.distance}


func break_part(id: int,point: Vector3,normal: Vector3,rubber: bool,joules: float,aim: Vector3) -> void:
	if rig.impacts.size()>=64:
		return
	var hit := {"i":id,"origin":[rig.state.x,rig.state.z],"p":Rig.pack(point),"n":Rig.pack(normal),"j":joules,"t":rubber}
	var old := rig.bodies.keys()
	var struck: int = rig.model.owner[id]
	rig.fracture(hit)
	for uid in rig.bodies:
		if uid!=0 and uid not in old:
			var v := aim*minf(6,sqrt(joules)/40)+Vector3.UP*2
			flying[uid] = {"v":v,"floor":.17 if rig.model.groups[uid].ids.size()==1 else .36}
	for uid in flying.keys():
		if not rig.bodies.has(uid):
			flying.erase(uid)
	if _regional_physics():
		regions.items.parts.fracture(regions.items,self,old,struck,aim,joules)
	if driver!="" and not rig.usable():
		_release("broken",_exit_point())
	dirty = true
