extends RefCounted
## Bounded temporary load. Only the owner inserts rigid bodies in its space.
const BOX := Vector3(.44,.33,.38)
const COUNT := 192
# One 16-bit slot per block on the wire. Only an explicit clear reuses slots.
const MAX_BATCHES := 341
const DETAIL_M := 60.0
const CULL_M := 100.0
const THROW_SPEED := 16.0
var next_batch := 0
var bodies := {}
var generation := 0
var last := {}
var serial := 0
var due := 0
var sent := 0
var received := 0
var dirty := 0
var published_frame := -1
var publications := 0
var packets := 0
var publish_us := 0
var views := {}
var last_motion := true
var can_publish := true
var shape := BoxShape3D.new()
var rest := preload("earth_cube_rest.gd").new()


func _init() -> void:
	shape.size = BOX


func clear() -> void:
	rest.clear()
	for entry in bodies.values():
		entry.body.free()
	bodies.clear()
	last.clear()
	next_batch = 0
	sent = 0
	received = 0
	views.clear()
	dirty = 4
	due = 0
	last_motion = true


func request(owner,row: Dictionary,mode: String,pitch := 0.0) -> String:
	if mode=="clear":
		generation += 1
		clear()
		owner.send("clear",{"generation":generation})
		return ""
	var pos := Vector3(row.position.x,row.position.y,row.position.z)
	if absf(pos.x)>52.0 or absf(pos.z)>52.0 or absf(pos.y)>40.0:
		return "OUT_OF_RANGE"
	if next_batch>=MAX_BATCHES:
		return "LIMIT"
	# The operator changes servers on this same ordered stream. Advance the
	# allocator on the peer even if none of these blocks ever cross the seam.
	var first := next_batch*COUNT
	next_batch += 1
	owner.send("batch",{"generation":generation,"next":next_batch})
	launch(owner,first,pos,row.orientation_yaw,mode,pitch)
	return ""


func launch(owner,first: int,pos: Vector3,yaw: float,mode: String,pitch: float) -> void:
	var basis := Basis(Vector3.UP,yaw)
	var direction := -(basis*Basis(Vector3.RIGHT,pitch)).z
	var center := pos - basis.z*4.0 + Vector3.UP*10.0
	if mode=="throw":
		center = pos + Vector3.UP*1.7 + direction*4.
		center.y = maxf(center.y,pos.y+1.35)
	# A launch that starts beyond the border is handed off on the next step.
	for i in COUNT:
		var offset := basis*Vector3((i%8-3.5)*.49,(floori(i/48.)-1.5)*.39,(floori(i/8.)%6-2.5)*.43)
		var v := offset*0.65 - Vector3.UP*0.5
		if mode=="throw":
			v = direction*THROW_SPEED
		_spawn(owner,{"id":first+i,"epoch":0,"at":Transform3D(basis,center+offset),
			"velocity":v,"spin":Vector3(offset.z,.35,offset.x)})
	due = 0
	last_motion = true


func _spawn(owner,data: Dictionary) -> void:
	var body := RigidBody3D.new()
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	body.set_meta("earth_cube",data.id)
	if rest.terrain==null:
		rest.setup(owner.space,BOX)
	body.max_contacts_reported = 8
	body.mass = 40.
	body.gravity_scale = 0.
	body.constant_force = Vector3.DOWN * 9.81 * body.mass
	body.transform = data.at
	body.linear_velocity = data.velocity
	body.angular_velocity = data.spin
	# Discrete at normal speed. Enable swept collision only if a step can
	# travel farther than the narrow side of the block.
	body.continuous_cd = body.linear_velocity.length_squared()>324.
	owner.space.add_child(body)
	bodies[data.id] = {"body":body,"epoch":data.epoch}
	last[data.id] = data.epoch


func accept(owner,kind: String,data: Dictionary) -> void:
	if kind == "clear":
		if data.generation > generation:
			clear()
			generation = data.generation
		return
	if data.generation != generation:
		return
	if kind=="batch":
		next_batch = maxi(next_batch,data.next)
		return
	for row in data.rows:
		if row.id<0 or row.id>=next_batch*COUNT:
			continue
		if last.get(row.id,-1) >= row.epoch or bodies.has(row.id):
			continue
		_spawn(owner,row)
		received += 1


func step(owner,points: Array) -> void:
	var now := Time.get_ticks_msec()
	rest.frame += 1
	var leaving := []
	for id in bodies.keys():
		var entry: Dictionary = bodies[id]
		var body: RigidBody3D = entry.body
		if body.freeze:
			points.append(body.position)
			continue
		if body.position.y < -80:
			print("[cubes] below world id=",id," at=",body.position)
			body.free()
			bodies.erase(id)
			dirty = 12
		elif owner.crosses(body.position):
			leaving.append({"id":id,"epoch":entry.epoch+1,"at":body.transform,"velocity":body.linear_velocity,
				"spin":body.angular_velocity})
			body.free()
			bodies.erase(id)
			dirty = 12
		else:
			rest.sample(id,entry)
			if not body.sleeping and not body.freeze:
				var fast := body.linear_velocity.length_squared()>324.
				if body.continuous_cd!=fast:
					body.continuous_cd = fast
			points.append(body.position)
	rest.flush()
	if not leaving.is_empty():
		sent += leaving.size()
		owner.send("loose",{"generation":generation,"rows":leaving})
	# A physics catch-up burst must never send multiple complete snapshots.
	var frame := Engine.get_process_frames()
	if can_publish and now>=due and frame!=published_frame and (not bodies.is_empty() or dirty>0):
		published_frame = frame
		due = now+(90 if last_motion else 400)
		dirty = maxi(0,dirty-1)
		var started := Time.get_ticks_usec()
		_publish(owner)
		publish_us += Time.get_ticks_usec()-started
		publications += 1


# Fixed slots keep each datagram below the transport MTU, including the
# JSON envelope. Quantization applies only to drawing. Transfers stay exact.
const PER_PAGE := 20
const STRIDE := 18


static func encode_pose(data: PackedByteArray,i: int,id: int,epoch: int,at: Transform3D) -> void:
	var base := i*STRIDE
	data.encode_u16(base,id)
	data.encode_u16(base+2,epoch)
	for axis in 3:
		data.encode_s16(base+4+axis*2,clampi(roundi(at.origin[axis]*100.),-32768,32767))
	var rotation := at.basis.get_rotation_quaternion()
	var q := Vector4(rotation.x,rotation.y,rotation.z,rotation.w)
	for axis in 4:
		data.encode_s16(base+10+axis*2,roundi(q[axis]*32767.))


static func decode_pose(data: PackedByteArray,base: int) -> Transform3D:
	var p := Vector3.ZERO
	var q := Vector4.ZERO
	for axis in 3:
		p[axis] = data.decode_s16(base+4+axis*2)*.01
	for axis in 4:
		q[axis] = data.decode_s16(base+10+axis*2)/32767.
	return Transform3D(Basis(Quaternion(q.x,q.y,q.z,q.w).normalized()),p)


# Evaluate distance per block. A pile behind the player must not drag a
# distant pile back into interest by shifting a shared centre.
func visible_groups(eye: Vector2) -> Dictionary:
	var groups := {}
	var far := []
	for id in bodies:
		var p: Vector3 = bodies[id].body.position
		var d := eye.distance_squared_to(Vector2(p.x,p.z))
		if d>=CULL_M*CULL_M:
			continue
		if d>=DETAIL_M*DETAIL_M:
			far.append(id)
			continue
		_include(groups,id)
	var n := mini(PER_PAGE,far.size())
	for j in n:
		_include(groups,far[floori(float(j*far.size())/n)])
	return groups


func _include(groups: Dictionary,id: int) -> void:
	var batch := floori(float(id)/COUNT)
	if not groups.has(batch):
		groups[batch] = []
	groups[batch].append(id)


func _publish(owner) -> void:
	var eyes: Dictionary = owner.observers()
	var moving := 0
	var total := Vector3.ZERO
	var active := {}
	for id in bodies:
		var body: RigidBody3D = bodies[id].body
		total += body.position
		if not body.sleeping and not body.freeze:
			moving += 1
			active[floori(float(id)/COUNT)] = true
	serial += 1
	last_motion = moving>0
	var center := total/maxi(bodies.size(),1)
	var now := Time.get_ticks_msec()
	for peer in views.keys():
		if not eyes.has(peer):
			views.erase(peer)
	for peer in eyes:
		var groups := visible_groups(eyes[peer])
		var shown := 0
		for ids in groups.values():
			shown += ids.size()
		var stats := {"generation":generation,"seq":serial,"count":bodies.size(),"shown":shown,
			"moving":moving,"sent":sent,"received":received,"y":center.y,"z":center.z}
		if not views.has(peer):
			views[peer] = {"groups":{},"heartbeat":0}
		var view: Dictionary = views[peer]
		var old: Dictionary = view.groups
		# Reliable retirement is sent once. Subsequent distant updates carry
		# counters only, with no serialized poses.
		for batch in old.keys():
			if not groups.has(batch) and _send_group(owner,peer,stats,batch,[],true):
				old.erase(batch)
		var candidates := []
		for batch in groups:
			var previous: Dictionary = old.get(batch,{})
			if previous.get("ids")!=groups[batch] or previous.get("active")!=active.has(batch) or now>=previous.get("due",0):
				candidates.append(batch)
		# Bound work on a spike and rotate older batches fairly. Re-send a
		# resting group occasionally to repair a lost final datagram.
		candidates.sort_custom(func(a,b): return old.get(a,{}).get("ms",-1)<old.get(b,{}).get("ms",-1))
		for batch in candidates.slice(0,2):
			# Bootstrap once on the reliable stream. Continuous motion stays
			# disposable so slow clients never queue a history of physics ticks.
			if _send_group(owner,peer,stats,batch,groups[batch],not old.has(batch)):
				var interval := 85 if active.has(batch) else 2500
				old[batch] = {"ids":groups[batch],"active":active.has(batch),"ms":now,"due":now+interval}
				view.heartbeat = now+400
		if now>=view.heartbeat or bodies.is_empty():
			_send_group(owner,peer,stats,-1,[],bodies.is_empty() and dirty==3)
			view.heartbeat = now+400


func _send_group(owner,peer: String,stats: Dictionary,batch: int,ids: Array,reliable: bool) -> bool:
	var data := PackedByteArray()
	data.resize(ids.size()*STRIDE)
	for i in ids.size():
		var id: int = ids[i]
		var entry: Dictionary = bodies[id]
		encode_pose(data,i,id,entry.epoch,entry.body.transform)
	var pages := maxi(1,ceili(float(ids.size())/PER_PAGE))
	var packet := stats.merged({"batch":batch,"size":ids.size(),"pages":pages})
	for page in pages:
		var chunk := data.slice(page*PER_PAGE*STRIDE,(page+1)*PER_PAGE*STRIDE)
		packet["page"] = page
		packet["poses"] = "" if chunk.is_empty() else Marshalls.raw_to_base64(chunk)
		if not owner.page(peer,packet,reliable):
			return false
		packets += 1
	return true
