extends RefCounted
## Bounded temporary load. Only the owner inserts rigid bodies in its space.
const BOX := Vector3(.44,.33,.38)
const COUNT := 192
const TTL := 30000
var bodies := {}
var generation := 0
var last := {}
var serial := 0
var due := 0
var sent := 0
var received := 0
var dirty := 0
var shape := BoxShape3D.new()


func _init() -> void:
	shape.size = BOX


func clear() -> void:
	for entry in bodies.values():
		entry.body.free()
	bodies.clear()
	last.clear()
	dirty = 12


func request(owner,row: Dictionary,mode: String) -> void:
	var pos := Vector3(row.position.x,row.position.y,row.position.z)
	if mode != "clear" and (absf(pos.x)>52.0 or absf(pos.z)>52.0 or absf(pos.y)>40.0):
		return
	generation = maxi(generation+1,owner.regions.generations.get("a",0)*1000000+1)
	clear()
	owner.send("clear",{"generation":generation})
	if mode == "clear":
		return
	var basis := Basis(Vector3.UP,row.orientation_yaw)
	var center := pos - basis.z*4.0 + Vector3.UP*10.0
	# Close to the tape, release on this side even when looking across.
	if owner.crosses(center,0.0):
		center.z = 18.5 if owner.role == "B" else 21.5
	for i in COUNT:
		var offset := Vector3((i%8-3.5)*.49,(floori(i/48.)-1.5)*.39,(floori(i/8.)%6-2.5)*.43)
		var v := offset*0.65 - Vector3.UP*0.5
		if mode == "throw":
			v.z -= 12.0
		_spawn(owner,{"id":i,"epoch":0,"at":Transform3D(basis,center+basis*offset),
			"velocity":basis*v,"spin":basis*Vector3(offset.z,.35,offset.x),"ttl":TTL})


func _spawn(owner,data: Dictionary) -> void:
	var body := RigidBody3D.new()
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	body.mass = 40.
	body.gravity_scale = 0.
	body.constant_force = Vector3.DOWN * 9.81 * body.mass
	body.transform = data.at
	body.linear_velocity = data.velocity
	body.angular_velocity = data.spin
	body.continuous_cd = true
	owner.space.add_child(body)
	bodies[data.id] = {"body":body,"expires":Time.get_ticks_msec()+data.ttl,"epoch":data.epoch}
	last[data.id] = data.epoch


func accept(owner,kind: String,data: Dictionary) -> void:
	if kind == "clear":
		if data.generation > generation:
			clear()
			generation = data.generation
		return
	if data.generation != generation:
		return
	for row in data.rows:
		if last.get(row.id,-1) >= row.epoch or bodies.has(row.id):
			continue
		_spawn(owner,row)
		received += 1


func step(owner,points: Array) -> void:
	var now := Time.get_ticks_msec()
	var leaving := []
	for id in bodies.keys():
		var entry: Dictionary = bodies[id]
		var body: RigidBody3D = entry.body
		if entry.expires <= now or body.position.y < -80:
			body.free()
			bodies.erase(id)
			dirty = 12
		elif owner.crosses(body.position):
			leaving.append({"id":id,"epoch":entry.epoch+1,"at":body.transform,"velocity":body.linear_velocity,
				"spin":body.angular_velocity,"ttl":entry.expires-now})
			body.free()
			bodies.erase(id)
			dirty = 12
		else:
			points.append(body.position)
	if not leaving.is_empty():
		sent += leaving.size()
		owner.send("loose",{"generation":generation,"rows":leaving})
	if now >= due and (not bodies.is_empty() or dirty>0):
		due = now+80
		dirty = maxi(0,dirty-1)
		_publish(owner)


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


func _publish(owner) -> void:
	var host = owner.regions.host
	var data := PackedByteArray()
	data.resize(bodies.size()*STRIDE)
	var moving := 0
	var total := Vector3.ZERO
	var i := 0
	for id in bodies:
		var entry: Dictionary = bodies[id]
		var body: RigidBody3D = entry.body
		total += body.position
		if not body.sleeping:
			moving += 1
		encode_pose(data,i,id,entry.epoch,body.transform)
		i += 1
	serial += 1
	var pages := maxi(1,ceili(float(i)/PER_PAGE))
	var packet := {"generation":generation,"seq":serial,"count":i,"moving":moving,"pages":pages,
		"sent":sent,"received":received,"y":total.y/maxi(i,1),"z":total.z/maxi(i,1)}
	for page in pages:
		var chunk := data.slice(page*PER_PAGE*STRIDE,(page+1)*PER_PAGE*STRIDE)
		packet["page"] = page
		packet["poses"] = "" if chunk.is_empty() else Marshalls.raw_to_base64(chunk)
		for peer in host._peer_to_player:
			host._send_on_channel(peer,"EARTH_LOOSE",packet,host.RealtimeChannelPolicy.SNAPSHOT,"UNRELIABLE_SEQUENCED")
