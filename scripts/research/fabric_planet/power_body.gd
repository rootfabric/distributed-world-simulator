extends "grid_body.gd"
const Network = preload("power_network.gd")
var net := Network.new()
var dials := {}
var bars := {}
var seams := []
var moving_rotors := []


func _ready() -> void:
	model = net
	net.bench()
	_create_shapes()


func _draw_part(m: Node3D,id: int,p: Dictionary) -> void:
	var s: Vector3 = p.size
	var panel := "2b4856"
	match p.kind:
		"base":
			shells[id] = MeshParts.block(m,Vector3.ZERO,s*0.995,panel)
			MeshParts.block(m,Vector3(0,-0.09,0.6),Vector3(3.96,0.10,0.02),"101f2c")
			var marker := MeshParts.block(m,Vector3(1.91 if id==0 else -1.91,0,0.61),Vector3(0.16,0.36,0.06),"ff9a3d")
			seams.append(marker)
			for i in 8:
				MeshParts.disc(m,Vector3(-1.75+i*0.50,0.06,0.6),0.032,0.03,"98a9b0")
		"battery":
			MeshParts.block(m,Vector3.ZERO,s,"182a33")
			for side in [-1,1]:
				MeshParts.block(m,Vector3(side*0.416,0,0),Vector3(0.08,0.82,0.88),"eb9540")
				MeshParts.block(m,Vector3(side*0.25,0.20,0.44),Vector3(0.11,0.026,0.02),"fff3d9")
				MeshParts.block(m,Vector3(side*0.25,0.42,0.15),Vector3(0.16,0.09,0.24),"d4773a")
			MeshParts.block(m,Vector3(-0.25,0.20,0.44),Vector3(0.026,0.11,0.02),"fff3d9")
			bars[id] = []
			for i in 10:
				bars[id].append(MeshParts.block(m,Vector3((i-4.5)*0.065,-0.09,0.44),Vector3(0.042,0.22,0.02),"5ff9bd",0.6))
		"pole":
			shells[id] = MeshParts.block(m,Vector3.ZERO,s,panel)
			for y in [-1.24,1.20]:
				MeshParts.block(m,Vector3(0,y,0),Vector3(0.20,0.13,0.23),"91a7af")
		"lamp":
			shells[id] = MeshParts.block(m,Vector3.ZERO,s,panel)
			MeshParts.block(m,Vector3(0,0.21,0),Vector3(1.02,0.05,0.53),"6f8b9f")
			lenses[id] = MeshParts.block(m,Vector3(0,0,0.24),Vector3(0.79,0.27,0.04),"ffe6ab")
			for x in [-0.20,0,0.20]:
				MeshParts.block(m,Vector3(x,0,0.266),Vector3(0.018,0.29,0.02),"36404a")
			var light := OmniLight3D.new()
			light.position = Vector3(0,-0.25,0.6)
			light.light_color = Color("ffdc98")
			light.omni_range = 4.1
			light.light_energy = 1.7
			m.add_child(light)
			lights[id] = light
		"motor","generator":
			var gen: bool = p.kind=="generator"
			var color := "e78739" if gen else "4092bc"
			MeshParts.block(m,Vector3.ZERO,s,"243747")
			for side in [-1,1]:
				MeshParts.block(m,Vector3(side*0.83,0,0),Vector3(0.12,1.5,0.95),color)
				for i in 6:
					MeshParts.block(m,Vector3(side*0.685,0.4-i*0.16,0.455),Vector3(0.114,0.056,0.018),"111a22")
			MeshParts.disc(m,Vector3(0,0,0.46),0.625,0.12,color)
			MeshParts.disc(m,Vector3(0,0,0.53),0.57,0.08,"101e29")
			var rotor := Node3D.new()
			m.add_child(rotor)
			rotor.position.z = 0.61
			dials[id] = rotor
			for i in 6:
				var blade := MeshParts.block(rotor,Vector3.ZERO,Vector3(0.11 if gen else 0.18,0.39,0.05),color if i==0 else "9aafb6")
				blade.rotation.z = i*TAU/6
				blade.position = Vector3.UP.rotated(Vector3.BACK,blade.rotation.z)*0.32
			MeshParts.disc(m,Vector3(0,0,0.658),0.148,0.095,color)


func refresh() -> void:
	var joined: bool = net.owner[net.ids.foot]==net.owner[net.ids.sled]
	for seam in seams:
		seam.material_override = MeshParts.paint("ffd357" if joined else "ec6748",0.42)
	for id in shells:
		var right: bool = net.owner[id]==net.owner[net.ids.sled]
		var hex := "258377" if joined or not right else "555eac"
		shells[id].material_override = MeshParts.paint(hex if net.supplied(id) else "414959")
	for id in lights:
		var on := net.lit.has(id)
		lights[id].visible = on
		lenses[id].material_override = MeshParts.paint("ffe8aa",1.6) if on else MeshParts.paint("415264")
	moving_rotors.clear()
	for id in dials:
		if (net.lit.has(id) or net.rates.get(id,0.0)<0) and net.enabled[id]:
			moving_rotors.append(id)
	set_process(not moving_rotors.is_empty())


func indicators(elapsed: float) -> void:
	for id in bars:
		var ratio: float = net.preview(id,elapsed)/net.stores[id].capacity
		for i in 10:
			bars[id][i].visible = i<ratio*10


func _process(dt: float) -> void:
	for id in moving_rotors:
		var speed: float = net.motors[id].speed if net.motors.has(id) else 3.2
		dials[id].rotation.z -= dt*speed


func separate() -> Dictionary:
	return _break_grid(net.ids.foot,500,Vector3.ZERO,Vector3.RIGHT)
