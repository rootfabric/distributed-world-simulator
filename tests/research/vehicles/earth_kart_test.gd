extends SceneTree
const Server = preload("res://scripts/research/vehicles/earth_kart_server.gd")
const Car = Server.Rig
var failures := 0
var checks := 0


class Soil:
	var hill = null
	var timber_obstacles := []
	var item_obstacles := []
	var map:
		get: return self
	var teleport:
		get: return self

	func point(x,y,z) -> Vector3:
		return Vector3(x,y,z)

	func destination(feet: Vector3) -> Dictionary:
		return {"position":{"y":feet.y}}


class Session:
	var _earth_soil := Soil.new()
	var _spatial_link = _earth_soil
	var _peer_to_player := {"p":"a","q":"b"}
	var _peer_to_session := {"p":"aa","q":"bb"}
	var _service = self
	var messages := []
	const RealtimeChannelPolicy = preload("res://scripts/network/realtime/realtime_channel_policy.gd")
	const Frame = preload("res://scripts/network/transports/v2/protocol_frame_v2.gd")
	var _last_error_code := ""
	var active := true

	func product_mutation_allowed(_p):
		return active

	func get_product_seam_state(_p):
		return {"region_id":"region/user1/b","transfer_state":"ACTIVE" if active else "TRANSFERRING"}

	func _send_on_channel(_peer,_kind,data,channel,delivery):
		var frame := Frame.create("frame/test/1","transport-session/test/1",1,channel,delivery,"planet_simulator.kart",data)
		var valid := Frame.validate(frame)
		if not valid.success:
			print(Frame.UtilsScript.canonicalize(data))
			_last_error_code = valid.error_code
		return valid.success

	func get_player(who):
		return {"position":{"x":100,"z":100},"connected":true,"transport_session_id":who+who}

	func _is_peer_compatible(_p,_s):
		return true

	func _send(_peer,_kind,p):
		messages.append(p)


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		print("FAIL ",label)
		failures += 1


func _initialize() -> void:
	call_deferred("run")


func _drive_from_station() -> void:
	var old = Car.Movement.earth_floor
	var soil := preload("res://scripts/world/earth/earth_regional_terrain.gd").new()
	Car.Movement.earth_floor = soil
	var buggy := Car.new()
	root.add_child(buggy)
	buggy.state.merge({"x":-5.0,"z":1.85,"h":0.0},true)
	# Station shovel dropped by the driver before boarding. Its broad-phase
	# box overlaps the lower corner of the front left wheel at rest.
	var pose := Transform3D(Basis(Vector3.UP,-3.091),Vector3(-5.032,.011,1.185))
	soil.update_item_obstacles({"shovel":{"key":"shovel"}},{"shovel":pose})
	check(soil.item_obstacles.size()==1 and buggy.blocked(buggy.state),"non-worker static obstacle")
	soil.rigid_items = true
	buggy.grid_enabled = false
	check(buggy.usable(),"unpowered seat remains available")
	var parked := buggy.state.duplicate()
	for i in 10:
		buggy.step(8)
	check(buggy.state == parked and buggy.model.watts == 0,"power off no drive or drain")
	buggy.grid_enabled = true
	for i in 30:
		buggy.step(5)
	check(buggy.state.x > -4 and buggy.state.s > 0 and buggy.stops == 0,"drive over loose station shovel")
	check(soil.item_obstacles.size()==1,"preserve pedestrian item obstacle")
	buggy.grid_enabled = false
	var charge: float = buggy.state.q
	var speed: float = buggy.state.s
	buggy.step(5)
	check(buggy.state.s > 0 and buggy.state.s < speed and buggy.state.q == charge and buggy.state.w == 0,"coast without power")
	for i in 45:
		buggy.step(Car.STOP)
	check(buggy.state.s==0 and buggy.state.q==charge,"brake remains mechanical")
	soil.timber_obstacles = [Car.Movement.walking_box(AABB(Car.pose(buggy.state).origin,Vector3.ONE))]
	check(buggy.blocked(buggy.state),"regional timber still solid")
	buggy.free()
	Car.Movement.earth_floor = old


func run() -> void:
	_drive_from_station()
	var view := preload("res://scripts/research/vehicles/earth_kart_client.gd").new()
	var frame := Node3D.new()
	root.add_child(frame)
	frame.position = Vector3(100,20,30)
	frame.add_child(view)
	view.add_child(view.rig)
	view.add_child(view.camera)
	view.add_child(view.hud)
	view.serial = 1
	view.app = {"_range":frame}
	var points := PackedVector3Array()
	var bounds := AABB(Car.pose(view.shown).origin-Vector3.ONE*3,Vector3.ONE*6)
	view.append_debug(points,bounds)
	var full := points.size()
	for id in view.rig.model.wheels:
		view.rig.forms[id].disabled = true
	points.clear()
	view.append_debug(points,bounds)
	check(full>points.size() and points.size()>0 and bounds.has_point(points[0]),"wheel and chassis debug in range frame")
	frame.free()
	var auth := Server.new()
	root.add_child(auth)
	var host := Session.new()
	auth.start(host)
	var car := auth.rig
	var other := Car.new()
	root.add_child(other)
	check(car.bodies.size()==1 and car.rebuilds==1 and car.usable(),"compiled")
	for i in 1000:
		car.step(4)
	check(not car.is_physics_processing() and car.steps==0 and car.state==Car.START,"idle")
	auth.driver = "a"
	auth.session = "aa"
	auth.tick = 60
	auth.epoch = 12
	var payload := {"type":"KART_DRIVE","epoch":12,"keys":[5,5,5],"seq":3,"x":999,"z":-999,"h":1,"s":20}
	auth.receive("q","bb",payload)
	auth.receive("p","old",payload)
	check(auth.seq==0 and car.steps==0,"non owner")
	payload.epoch = 10
	auth.receive("p","aa",payload)
	check(auth.seq==0,"previous epoch")
	payload.epoch = 12
	auth.expires = 150
	host.active = false
	auth.receive("p","aa",payload)
	auth.receive("p","aa",{"type":"KART_LEAVE","epoch":12})
	auth.advance(61)
	check(auth.seq==0 and auth.driver=="a" and auth.expires==150 and auth.region=="A","seam suspended")
	host.active = true
	auth.advance(62)
	check(auth.region=="B" and auth.epoch==12,"seam activated")
	auth.receive("p","aa",payload)
	check(auth.seq==3 and auth.corrections==1 and absf(car.state.z-4)<.1,"forged position")
	auth.receive("p","aa",payload)
	check(car.steps==3,"duplicate")
	payload.seq = 70
	auth.receive("p","aa",payload)
	check(auth.seq==3,"missing history")
	payload.seq = 6
	payload.keys = [5,10,5]
	auth.receive("p","aa",payload)
	check(auth.seq==3,"malformed control")
	payload.keys = [5,5,5,5,5,5]
	for i in 6:
		other.step(5)
	for key in ["x","z","h","s"]:
		payload[key] = other.state[key]
	auth.receive("p","aa",payload)
	check(auth.seq==6 and auth.corrections==1 and car.state==other.state,"overlap")
	check(car.state.q==Car.START.q-1440 and car.state.w==14400 and car.model.stores[car.model.battery].joules==car.state.q,"charge")
	# A shot hits the front left motor-wheel assembly. Replay material coordinates
	# on a second instance as on a newly joined client.
	car.show_state(car.state)
	var s := Car.pose(car.state)
	var h := car.pick(s*Vector3(.87,.435,-3),s.basis.z)
	check(h and h.id==car.model.ids.wheel_front_l,"ray")
	var event := {"i":h.id,"p":Car.pack(h.point),"n":Car.pack(h.normal),"j":67600,"t":h.rubber}
	for i in 3:
		car.fracture(event)
		other.fracture(event)
		if car.bodies.size()>1:
			break
	check(car.bodies.size()>1 and car.model.graph.broken>0,"fracture")
	check(car.model.owner==other.model.owner and car.model.graph.broken==other.model.graph.broken,"topology")
	print("groups=",car.bodies.size()," breaks=",car.model.graph.broken," wheels=",car.model.wheels_live.size())
	auth.send("p",true)
	check(host._last_error_code=="","reliable protocol")
	var soil := host._earth_soil
	Car.Movement.earth_floor = soil
	other.state.merge({"x":0.0,"z":0.0,"s":14.0,"h":0.0},true)
	soil.timber_obstacles = [AABB(Vector3(3,0,-.5),Vector3(1,5,1))]
	for i in 30:
		other.step(5)
	check(other.stops>0 and other.state.x<2,"maximum speed trunk")
	soil.timber_obstacles = [AABB(Vector3(.5,0,.46),Vector3(.9,.3,.9))]
	check(other.blocked({"x":0,"z":0,"h":0}),"stump wheel")
	soil.timber_obstacles.clear()
	soil.item_obstacles = [AABB(Vector3(.5,0,-.5),Vector3(1,1,1))]
	check(other.blocked({"x":0,"z":0,"h":0}),"crate")
	car.state.merge({"x":0.0,"z":0.0,"s":14.0,"h":0.0},true)
	soil.item_obstacles = [AABB(Vector3(-.5,0,-2),Vector3(1,1,4))]
	auth.receive("p","aa",{"type":"KART_LEAVE","epoch":auth.epoch})
	check(auth.driver=="a","blocked on both sides")
	soil.item_obstacles.clear()
	auth.receive("p","aa",{"type":"KART_LEAVE","epoch":auth.epoch})
	check(auth.driver=="" and auth.coasting(),"exit at maximum speed")
	var next := {}
	auth.project("a",{"transport_session_id":"aa"},next)
	check(next.get("velocity",{}).get("x")==14 and absf(next.position.z)>1.5,"exit velocity and separation")
	auth.advance(63)
	check(car.state.x>0 and car.state.s<14 and car.state.s>13,"coasting")
	Car.Movement.earth_floor = null
	host._service = null
	auth.free()
	other.free()
	print("EARTH_KART checks=",checks," failures=",failures)
	quit(int(failures>0))
