extends "../fabric_planet/ev_car.gd"
## +X forward, +Z right. All anchors in chassis coordinates, metres.
const SEAT := Vector3(-.19,.77,0)
const HUB := Vector3(.35,1.06,0)
const P = preload("kart_shapes.gd")
const DARK := "192937"
const SUN := "ff8124"
var paint := SUN
var helm: Node3D
var grips := []

class Chassis extends Model:
	var missing := {}

	# Suppress disconnected axles while compiling power, keeping the
	# permanent damage ledger intact across a workshop refit.
	func _power() -> void:
		if missing.is_empty():
			super._power()
			return
		var damage := failed_motors
		failed_motors = damage.duplicate()
		for wheel in wheels:
			var motor: int = axle[wheel]
			if missing.has("battery") or missing.has(parts[wheel].key) or missing.has(parts[motor].key):
				failed_motors[motor] = true
		super._power()
		failed_motors = damage
		for wheel in wheels:
			if missing.has(parts[wheel].key):
				wheels_live.erase(wheel)

	func _init() -> void:
		super(true)
		span = 2.7
		var base := _piece("core",Vector3(0,.4,0),Vector3(2.44,.16,1),106,"frame",-1,0)
		battery = _piece("battery",Vector3(-.86,.64,0),Vector3(.66,.32,.92),85,"battery",base,.38)
		storage(battery,PACK_J,PACK_J)
		var seat := _piece("seat",Vector3(-.18,.57,0),Vector3(.64,.18,.62),14,"frame",base,.12)
		_piece("back",Vector3(-.45,.94,0),Vector3(.1,.56,.61),7,"frame",seat,.07)
		_piece("column",Vector3(.53,.77,0),Vector3(.12,.58,.13),6,"frame",base,.065)
		_sheet("nose",Vector3(.91,.6,0),Vector3(.60,.24,.91),base)
		for x in [-1,1]:
			var end := "front" if x==1 else "rear"
			_piece(end+"_bar",Vector3(1.28*x,.4,0),Vector3(.12,.14,1.24),9,"bumper",base,.19)
			for side in [-1,1]:
				var suffix := end+("_r" if side>0 else "_l")
				var motor := _piece("motor_"+suffix,Vector3(.87*x,.435,.6*side),Vector3(.32,.31,.2),15,"motor",base,.18)
				drive(motor,3600,.9,18)
				enabled[motor] = false
				var wheel := _piece("wheel_"+suffix,Vector3(.87*x,RADIUS,.88*side),Vector3(.87,.87,.36),18,"wheel",motor,.34)
				wheels.append(wheel)
				axle[wheel] = motor
		layers.compile(self,cells)
		compile()


func _init() -> void:
	super(Chassis.new())


func _skin(id: int,p: Dictionary) -> Node3D:
	if p.style in ["motor","wheel"]:
		return super._skin(id,p)
	var n := CarSkin.SkinPanel.new()
	var ink := paint if p.key in ["core","nose","battery"] else DARK
	P.box(n,Vector3.ZERO,p.size,ink)
	for z in [-1,1]:
		match p.key:
			"core":
				P.box(n,Vector3(0,-.02,.502*z),Vector3(2.4,.06,.01),DARK)
				P.box(n,Vector3(0,.06,.55*z),Vector3(.70,.08,.105),DARK)
				for i in 6:
					P.box(n,Vector3(.1*i-.25,.104,.55*z),Vector3(.045,.01,.09),"9eafb4")
			"seat":
				P.box(n,Vector3(0,.035,.274*z),Vector3(.61,.18,.09),"425b69")
			"back":
				P.box(n,Vector3(.045,0,.274*z),Vector3(.14,.56,.085),"425b69")
			"battery":
				P.box(n,Vector3(0,0,.46*z),Vector3(.5,.16,.015),DARK)
				for i in 6:
					P.box(n,Vector3(.073*i-.18,0,.474*z),Vector3(.047,.082,.018),"49f4ce",.45)
				P.box(n,Vector3(-.331,.05,.3*z),Vector3(.026,.075,.238),"fa4934",1.25)
				P.rod(n,Vector3(.23,.14,.36*z),Vector3(.23,.93,.36*z),.038,DARK)
				P.rod(n,Vector3(-.19,.16,.36*z),Vector3(.23,.85,.36*z),.027,DARK)
			"nose":
				P.box(n,Vector3(.33,.02,.27*z),Vector3(.02,.067,.226),"fff9d8",2)
			"front_bar","rear_bar":
				P.box(n,Vector3(0,0,.54*z),Vector3(.13,.15,.075),"d7e1df")
	match p.key:
		"battery":
			P.box(n,Vector3(0,.16,0),Vector3(.64,.04,.92),DARK)
			P.rod(n,Vector3(.23,.93,-.36),Vector3(.23,.93,.36),.038,DARK)
		"back":
			P.box(n,Vector3(-.025,.34,0),Vector3(.135,.15,.33),DARK)
			for i in 4:
				P.box(n,Vector3(.052,.10*i-.14,0),Vector3(.012,.015,.37),"425b69")
		"nose":
			P.box(n,Vector3(0,.123,0),Vector3(.61,.012,.295),DARK)
			P.box(n,Vector3(0,.13,.095),Vector3(.61,.004,.026),"ffefce")
			P.box(n,Vector3(.303,.01,0),Vector3(.04,.17,.854),DARK)
		"column":
			_steering(n,HUB-p.center)
	n.prepare(model.cells[id],false)
	return n


func _steering(n: Node3D,h: Vector3) -> void:
	P.rod(n,Vector3(0,.19,0),h,.036,DARK)
	helm = Node3D.new()
	n.add_child(helm)
	helm.position = h
	set_helm(0)
	var ring := TorusMesh.new()
	ring.inner_radius = .165
	ring.outer_radius = .209
	P.mesh(helm,ring,Vector3.ZERO,"101c28").rotation.z = PI/2
	for i in 3:
		var spoke := Vector3.UP.rotated(Vector3.RIGHT,PI+i*TAU/3)
		P.rod(helm,Vector3.ZERO,spoke*.18,.018,"a8b6b9")
	P.rod(helm,Vector3.LEFT*.04,Vector3.RIGHT*.04,.055,paint)
	P.box(helm,Vector3.UP*.187,Vector3(.048,.048,.035),paint)
	for side in [-1,1]:
		var grip := Marker3D.new()
		helm.add_child(grip)
		grip.position = Vector3(0,.028,.185*side)
		grips.append(grip)


func set_helm(turn: float) -> void:
	helm.basis = Basis(Vector3.BACK,-.48)*Basis(Vector3.RIGHT,-turn*1.12)


func command(demand: float,turn: float,stop: bool,dt: float) -> void:
	var steer := move_toward(steering,turn,dt*3.6)
	set_helm(steer)
	controls(demand if demand*speed()<14.0 else 0.0,steer,stop)
