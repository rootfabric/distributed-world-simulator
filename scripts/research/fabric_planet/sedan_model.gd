extends "ev_model.gd"
## One connectivity graph. Only the six load paths via the sills carry the roof.
const TRACK := 1.04
const AXLE_X := 2.26
const Pack = preload("sedan_pack.gd")
var pack: Pack
var reinforced := false
var posts := []
var sills := []
var doors := []
var shells := {}
var lamps := []
var cable := -1
var cargo := -1
var lights := false
var wire_ok := true


func _init(section_only := false,count := 10000,heavy := false,coach = null) -> void:
	super(true)
	pack = Pack.new(count)
	reinforced = heavy
	_section()
	if not section_only:
		_complete()
		if coach:
			coach.weigh(self)
	layers.compile(self,cells)
	compile()
	assert(groups.size()==1,"Disconnected sedan at assembly")


func _section() -> void:
	var floor_id := _piece("core",Vector3(0,0.475,0),Vector3(3.46,0.20,1.86),165,"frame",-1,0)
	battery = _piece("battery",Vector3(0,0.675,0),Pack.SIZE,pack.recipe.weight,"battery",floor_id,1.7)
	storage(battery,pack.recipe.joules,pack.recipe.joules)
	var roof := _piece("roof",Vector3(0,1.90,0),Vector3(2.58,0.10,2.12),39,"sheet",-1,0)
	shells[roof] = "roof"
	for side: int in [-1,1]:
		var sill := _piece("sill"+str(side),Vector3(0,0.475,side*1.00),Vector3(3.52,0.19,0.18),23,"frame",floor_id,1.4)
		sills.append(sill)
		for i: int in [-1,0,1]:
			var post := _piece("post%d_%d"%[side,i],Vector3(i*1.475,1.2075,side*0.949),
				Vector3(0.56 if i else 0.095,1.315,0.11),8.2,"frame",sill,0.21)
			posts.append(post)
			join_parts(post,roof,Stock.STEEL,0.20)


func release(id: int) -> bool:
	var uid: int = owner[id]
	var before := graph.broken
	for index in graph.adjacent[id]:
		var bond: Dictionary = graph.bonds[index]
		if bond.damage<1:
			bond.damage = 1.0
			graph.broken += 1
	if graph.broken==before:
		return false
	_partition(uid,{"groups":graph.components(groups[uid].ids)},Time.get_ticks_usec())
	return true


func _complete() -> void:
	for side: int in [-1,1]:
		for end: int in [-1,1]:
			var door := _piece("door%d_%d"%[side,end],Vector3(end*0.82,1.115,side*TRACK),
				Vector3(1.64,1.44,0.21),37.1887391873772+(3.0 if reinforced else 0.0),"door",sills[int(side>0)],0.22)
			doors.append(door)
	for end: int in [-1,1]:
		var key := "front" if end>0 else "rear"
		var rail := _piece(key,Vector3(2.29*end,0.51,0),Vector3(1.18,0.22,1.30),61,"frame",ids.core,4.0)
		var face := _piece(key+"_face",Vector3(2.86*end,0.855,0),Vector3(0.16,0.65,2.24),13,"sheet",rail,0.26)
		_piece(key+"_bar",Vector3(2.95*end,0.52,0),Vector3(0.18,0.22,2.33),16,"bumper",rail,0.52)
		var cover := _piece(key+"_cover",Vector3(2.27*end,1.245,0),Vector3(1.30,0.18,2.24),17,"sheet",face,0.16)
		shells[cover] = "deck"
		var pane := _piece(key+"_glass",Vector3(1.47*end,1.59,0),Vector3(0.51,0.56,1.87),9,"screen",cover,0.08)
		for side: int in [-1,1]:
			var suffix := key+("_r" if side>0 else "_l")
			var wing := _piece("wing_"+suffix,Vector3(end*2.28,0.83,side*1.17),Vector3(1.36,0.90,0.18),8,"sheet",face,0.13)
			shells[wing] = "wing"
			join_parts(cover,wing,Stock.ALLOY,0.12)
			var motor := _piece("motor_"+suffix,Vector3(end*AXLE_X,0.53,side*0.775),Vector3(0.45,0.34,0.27),22,"motor",rail,0.62)
			drive(motor,MOTOR_W,0.90,18.0)
			enabled[motor] = false
			var wheel := _piece("wheel_"+suffix,Vector3(end*AXLE_X,RADIUS,side*1.075),Vector3(0.87,0.87,0.36),23,"wheel",motor,0.76)
			wheels.append(wheel)
			axle[wheel] = motor
			var lamp := _piece("light_"+suffix,Vector3(end*2.95,1.02,side*0.807),Vector3(0.06,0.11,0.54),0.64,"lamp",face,0.08)
			load_device(lamp,18,10)
			enabled[lamp] = false
			lamps.append(lamp)
	cable = _piece("wire",Vector3(0.35,0.414,0.939),Vector3(0.69,0.075,0.34),0.6,"wire",ids.core,0.09)
	cargo = _piece("crate",Vector3(-2.03,0.895,0),Vector3(0.68,0.56,1.12),65,"deck",ids.rear,0.15)


func circuit(on: bool) -> void:
	wire_ok = on
	enabled[battery] = on and not pack_failed
	groups[owner[battery]].erase("plan")
	_power()


func headlamps(on: bool) -> void:
	lights = on
	for lamp in lamps:
		if enabled[lamp]!=on:
			switch_device(lamp)


func damage(id: int,point: Vector3,ray: Vector3,joules: float,rubber := false) -> Dictionary:
	if id==cable and joules>=70:
		circuit(false)
		return {"severed":0,"puncture":false,"depth":0.0,"material":"Кабель перебит"}
	var result := super.damage(id,point,ray,joules,rubber)
	if not result:
		return result
	if id==battery and joules>=200:
		pack.puncture(point-parts[id].center,stores[id])
		groups[owner[id]].erase("plan")
		_power()
	return result
