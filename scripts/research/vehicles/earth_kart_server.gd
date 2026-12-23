extends Node3D
## M3 owns the seat, damage journal and the admitted transform. The driver
## sends poses with overlapping input history, not one RPC per steering event.
const Rig = preload("earth_kart.gd")
const Check = preload("res://scripts/world/earth/earth_teleport.gd")
var rig := Rig.new()
var host
var driver := ""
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
var dirty := false
var last_note := {}


func start(server) -> void:
	host = server
	add_child(rig)
	rig.name = "EarthBuggy"


func _note(peer: String,reason: String) -> void:
	rejects += 1
	if tick>=last_note.get(peer,0):
		host._send(peer,"KART_NOTE",{"reason":reason})
		last_note[peer] = tick+12


func _release(reason: String,place: Variant=null) -> void:
	if place!=null:
		exits[driver] = {"at":place,"session":session,"until":tick+120}
	print("[kart] release ",driver," ",reason," epoch=",epoch," seq=",seq)
	driver = ""
	session = ""
	epoch += 1
	seq = 0
	rig.state.s = 0.0
	rig.state.r = 0.0
	rig.state.w = 0.0
	rig.model.throttle(false)
	rig.show_state(rig.state)
	dirty = true


func _exit_point() -> Variant:
	for side in [1,-1]:
		var at := Rig.pose(rig.state)*Vector3(-.13,0,side*1.64)
		var allowed := true
		for other in host._peer_to_player.values():
			if other==driver:
				continue
			var p: Dictionary = host._service.get_player(other).position
			if Vector2(p.x-at.x,p.z-at.z).length()<.74:
				allowed = false
		for z in [.94,1.30,1.64]:
			var q := Rig.pose(rig.state)*Vector3(-.13,0,side*z)
			var feet: Vector3 = host._earth_soil.map.point(q.x,.02,q.z)
			if not host._spatial_link.teleport.destination(feet).has("position"):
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
	if p.type=="KART_SYNC":
		if tick>=last_note.get(peer,0):
			last_note[peer] = tick+30
			send(peer,true)
		return
	if p.get("epoch")!=epoch:
		if p.type!="KART_DRIVE":
			_note(peer,"stale")
		return
	if p.type=="KART_ENTER":
		if driver!="" or exits.has(who):
			_note(peer,"taken")
			return
		if not rig.usable() or not host._service.product_mutation_allowed(who) or host._spatial_link.teleport.pending.has(who):
			_note(peer,"unavailable")
			return
		if not host._service.get_canonical_item_graph_port().earth_hand_ids(who).is_empty():
			_note(peer,"hands")
			return
		var pos: Dictionary = row.position
		var offset := Rig.pose(rig.state).affine_inverse()*Vector3(pos.x,pos.y,pos.z)
		if absf(offset.y)>.45 or Vector2(offset.x,offset.z).length()>2.35:
			_note(peer,"far")
			return
		driver = who
		epoch += 1
		session = sid
		last_drive = tick
		credit = 12
		expires = tick+150
		seq = 0
		dirty = true
		print("[kart] grant ",who," epoch=",epoch)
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
		if absf(rig.state.s)>.45:
			_note(peer,"speed")
			return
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
	if end<=seq:
		return
	var available := mini(48,credit+tick-last_drive)
	if end-seq>available or end-seq>codes.size():
		# Never skip missing controls or grant an unbounded catch-up burst.
		return
	for code in codes:
		if not Check.valid_integer(code,0,Rig.STOP):
			return
	for key in ["x","z","h","s"]:
		if typeof(p.get(key)) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(p[key]):
			return
	for i in range(codes.size()-(end-seq),codes.size()):
		rig.step(int(codes[i]))
	credit = available-(end-seq)
	last_drive = tick
	var s := rig.state
	var delta := Vector2(p.x-s.x,p.z-s.z).length()
	if delta<.0000001 and absf(p.s-s.s)<.0001 and absf(p.h-s.h)<.0000001:
		s.x = float(p.x)
		s.z = float(p.z)
		s.h = float(p.h)
	else:
		corrections += 1
	seq = end
	expires = tick+150
	rig.show_state(s)


# Called after the regional movement worker, before the ordinary SM1
# ownership decision. There is only one player identity and one handoff.
func project(who: String,record: Dictionary,next: Dictionary) -> void:
	var at: Vector3
	if driver==who and record.transport_session_id==session:
		at = Rig.pose(rig.state).origin
		next.orientation_yaw = wrapf(rig.state.h-PI/2,-PI,PI)
	elif exits.has(who) and record.transport_session_id==exits[who].session:
		at = exits[who].at
		exits.erase(who)
	else:
		return
	next.position = {"x":at.x,"y":at.y,"z":at.z}
	next.velocity = {"x":0.0,"y":0.0,"z":0.0}


func regional_row() -> Dictionary:
	var s := rig.state
	return {"id":Rig.ID,"region":region,"driver":driver,"epoch":epoch,"seq":seq,
		"x":s.x,"z":s.z,"heading":s.h,"speed":s.s,"charge":s.q,
		"revision":rig.impacts.size(),"groups":rig.bodies.size(),"crossings":crossings}


func send(peer: String,base: bool) -> void:
	serial += 1
	var frame := {"vehicle":Rig.ID,"serial":serial,"tick":tick,"epoch":epoch,"seq":seq,
		"driver":driver,"region":region,"crossings":crossings,"motion":rig.state,
		"damage":rig.impacts.size(),"loose":rig.loose(),"corrections":corrections,"rejects":rejects}
	if base:
		frame["journal"] = rig.impacts
		if not host._send_on_channel(peer,"KART_BASE",frame,host.RealtimeChannelPolicy.RESYNC,"RELIABLE_ORDERED"):
			print("[kart] base not sent ",host._last_error_code)
		elif rig.impacts:
			print("[kart] damage sent ",serial," ",rig.impacts.size())
	else:
		host._send_on_channel(peer,"KART_FRAME",frame,host.RealtimeChannelPolicy.SNAPSHOT,"UNRELIABLE_SEQUENCED")


func advance(now: int) -> void:
	tick = now
	for who in exits.keys():
		if tick>exits[who].until:
			exits.erase(who)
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
	for uid in flying.keys():
		var part: RigidBody3D = rig.bodies[uid]
		var job: Dictionary = flying[uid]
		job.v.y -= 9.81*Rig.DT
		part.position += job.v*Rig.DT
		part.rotate_y(2.0*Rig.DT)
		if part.position.y<=job.floor and job.v.y<0:
			part.position.y = job.floor
			flying.erase(uid)
			dirty = true
	if dirty or tick%30==0 or ((driver!="" or flying) and tick%3==0):
		for peer in host._peer_to_player:
			send(peer,dirty)
		dirty = false


func hit(start: Vector3,ray: Vector3,reach: float,joules: float) -> Dictionary:
	if rig.impacts.size()>=64:
		return {}
	var map = host._earth_soil.map
	var a: Vector3 = map.inverse(start)
	var b: Vector3 = map.inverse(start+ray*reach)
	var h := rig.pick(a,a.direction_to(b),a.distance_to(b))
	if not h:
		return {}
	var hit := {"i":h.id,"p":Rig.pack(h.point),"n":Rig.pack(h.normal),"j":joules,"t":h.rubber}
	var old := rig.bodies.keys()
	rig.fracture(hit)
	for uid in rig.bodies:
		if uid!=0 and uid not in old:
			var v := a.direction_to(b)*minf(6,sqrt(joules)/40)+Vector3.UP*2
			flying[uid] = {"v":v,"floor":.17 if rig.model.groups[uid].ids.size()==1 else .36}
	for uid in flying.keys():
		if not rig.bodies.has(uid):
			flying.erase(uid)
	if driver!="" and not rig.usable():
		_release("broken",_exit_point())
	dirty = true
	return {"target":"kart","part":h.id,"point":start+ray*a.distance_to(h.world)}
