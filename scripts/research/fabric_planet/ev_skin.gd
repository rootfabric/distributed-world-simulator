extends RefCounted
const SkinPanel = preload("crash_panel.gd")
const Model = preload("ev_model.gd")
const ORANGE := "ed852c"
const STEEL := "344452"
const TRIM := "142332"
const GLASS := "24526a"


static func mesh(parent: Node3D,shape: Mesh,at: Vector3,hex: String,glow := 0.0) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = shape
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(hex)
	if glow>0:
		mat.emission_enabled = true
		mat.emission = Color(hex)
		mat.emission_energy_multiplier = glow
	m.material_override = mat
	m.position = at
	parent.add_child(m)
	return m


static func box(parent: Node3D,at: Vector3,size: Vector3,hex: String,glow := 0.0) -> MeshInstance3D:
	var b := BoxMesh.new()
	b.size = size
	return mesh(parent,b,at,hex,glow)


static func cylinder(parent: Node3D,r: float,d: float,z: float,hex: String) -> MeshInstance3D:
	var s := CylinderMesh.new()
	s.top_radius = r
	s.bottom_radius = r
	s.height = d
	s.radial_segments = 32
	var m := mesh(parent,s,Vector3(0,0,z),hex)
	m.rotation.x = PI/2
	return m


static func wheel(parent: Node3D,side: float) -> void:
	var rubber := cylinder(parent,0.425,0.35,0,"171e24")
	rubber.set_meta("tyre",true)
	for z in [1,-1]:
		var ring := TorusMesh.new()
		ring.inner_radius = 0.316
		ring.outer_radius = 0.42
		var band := mesh(parent,ring,Vector3(0,0,0.145*z),"26303a")
		band.rotation.x = PI/2
		band.set_meta("tyre",true)
	cylinder(parent,0.298,0.364,0,"a0adad")
	cylinder(parent,0.263,0.37,0,"263443")
	for i in 6:
		var angle := TAU*i/6
		var spoke := box(parent,Vector3.UP.rotated(Vector3.BACK,angle)*0.174+Vector3.BACK*side*0.196,Vector3(0.068,0.186,0.026),"becbd1")
		spoke.rotation.z = angle
	cylinder(parent,0.093,0.414,0,ORANGE)


static func make(p: Dictionary,cell: Model.Cage) -> SkinPanel:
	var part := SkinPanel.new()
	var key: String = p.key
	var size: Vector3 = p.size
	var side: float = p.side
	match p.style:
		"wheel":
			wheel(part,side)
		"battery":
			box(part,Vector3.ZERO,size,"135272")
			for z in [-1,1]:
				for i in 10:
					box(part,Vector3(i*0.105-0.475,0,z*0.798),Vector3(0.065,0.115,0.018),"39dbc4",0.5)
				for x in [-1,1]:
					box(part,Vector3(x*0.59,0,z*0.796),Vector3(0.055,0.3,0.022),TRIM)
		"frame":
			box(part,Vector3.ZERO,size,STEEL)
			for z in [-1,1]:
				box(part,Vector3(0,-0.086,z*size.z/2),Vector3(size.x,0.043,0.07),"a4b1b9")
		"motor":
			cylinder(part,0.176,size.z,0,"c47341")
		"bumper":
			box(part,Vector3.ZERO,size,TRIM)
			box(part,Vector3(signf(p.center.x)*0.085,0,0),Vector3(0.016,0.056,1.68),"b3c0c9")
		"screen":
			box(part,Vector3.ZERO,size,GLASS)
			if key.begins_with("glass"):
				for x in [-0.69,0.15,0.69]:
					box(part,Vector3(x,0,0),Vector3(0.062,size.y,0.092),TRIM)
				box(part,Vector3(0,0.199,side*0.031),Vector3(1.34,0.036,0.012),"5793a7")
			else:
				for z in [-0.71,0.71]:
					box(part,Vector3(0,0,z),Vector3(0.084,size.y,0.065),TRIM)
				box(part,Vector3(0,-0.258,0),Vector3(0.08,0.15,1.39),TRIM)
		_:
			box(part,Vector3.ZERO,size,ORANGE)
			if key.ends_with("face"):
				var x := signf(p.center.x)*0.055
				box(part,Vector3(x,0.02,0),Vector3(0.024,0.23,1.55),TRIM)
				for z in [-1,1]:
					box(part,Vector3(x*1.42,0.03,z*0.562),Vector3(0.03,0.092,0.366),"cfffff" if x>0 else "ff4936",1.0)
			elif key.begins_with("door"):
				box(part,Vector3(0,-0.067,side*0.04),Vector3(1.46,0.06,0.018),TRIM)
				for i in 3:
					box(part,Vector3(0.33+i*0.10,0,side*0.044),Vector3(0.054,0.254,0.02),"ffe8be").rotation.z = -0.32
				box(part,Vector3(-0.43,0.04,side*0.045),Vector3(0.2,0.045,0.02),TRIM)
			else:
				for z in [-1,1]:
					box(part,Vector3(0,0.049,z*0.48),Vector3(size.x,0.012,0.13),TRIM)
					box(part,Vector3(0,0.05,z*0.36),Vector3(size.x,0.013,0.035),"ffe2ac")
				if key=="rear_cover":
					for i in 6:
						box(part,Vector3(-0.45+i*0.17,0.057,0),Vector3(0.07,0.02,0.57),STEEL)
	part.prepare(cell,false)
	return part
