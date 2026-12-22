extends RefCounted
const HullPanel = preload("crash_panel.gd")
## Rendering only. Every piece stays parented to its own collision part.
const INK := Color("172330")
const STEEL := Color("42576b")
const SILVER := Color("acbfca")
const IVORY := Color("e5e8dc")
const OCHRE := Color("ff812c")
const AQUA := Color("55ffe5")
const GLASS := Color("176080")
const RUBBER := Color("111822")
const RED := Color("ff4235")
const OAK := Color("b26b38")
var mats := {}
var holder: Node3D


func _mesh(mesh: Mesh, at: Vector3, tint: Color, angles := Vector3.ZERO) -> MeshInstance3D:
	if not mats.has(tint):
		var m := StandardMaterial3D.new()
		m.albedo_color = tint
		m.metallic = 0.25
		m.roughness = 0.43
		if tint in [GLASS,AQUA,RED]:
			m.roughness = 0.19
			m.emission_enabled = true
			m.emission = tint
			m.emission_energy_multiplier = 0.28 if tint==GLASS else 1.5
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		mats[tint] = m
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mats[tint]
	mi.position = at
	mi.rotation_degrees = angles
	holder.add_child(mi)
	return mi


func box(at: Vector3, size: Vector3, tint: Color, angles := Vector3.ZERO) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_mesh(mesh,at,tint,angles)


func _disc(at: Vector3, radius: float, h: float, tint: Color, wheel := false) -> void:
	var m := CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius
	m.height = h
	m.radial_segments = 32
	_mesh(m,at,tint,Vector3(90 if wheel else 0,0,0))


func _ring(at: Vector3, radius: float, tube: float, tint: Color) -> void:
	var m := TorusMesh.new()
	m.inner_radius = radius-tube
	m.outer_radius = radius+tube
	m.rings = 40
	m.ring_segments = 8
	_mesh(m,at,tint)


func _shell(d: Vector3, tint: Color, taper: float, offset := 0.0) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts := []
	for y in [-1,1]:
		for xz in [Vector2(-1,-0.66),Vector2(-0.78,-1),Vector2(0.78,-1),Vector2(1,-0.66),
				Vector2(1,0.66),Vector2(0.78,1),Vector2(-0.78,1),Vector2(-1,0.66)]:
			var scale: float = taper if y>0 else 1.0
			pts.append(Vector3(xz.x*scale,y,xz.y*scale)*d*0.5+Vector3.RIGHT*(offset if y>0 else 0.0))
	for i in 8:
		var j := (i+1)%8
		for index in [i,j,i+8,i+8,j,j+8]:
			st.add_vertex(pts[index])
		if i>0 and i<7:
			for index in [0,j,i,8,i+8,j+8]:
				st.add_vertex(pts[index])
	st.generate_normals()
	_mesh(st.commit(),Vector3.ZERO,tint)


func _fan() -> void:
	_disc(Vector3.ZERO,1.01,0.45,STEEL)
	_disc(Vector3.UP*0.234,0.91,0.025,INK)
	for y in [-1,1]:
		_ring(Vector3.UP*0.27*y,0.925,0.118,IVORY)
		_ring(Vector3.UP*0.204*y,1.002,0.034,OCHRE)
		_ring(Vector3.UP*0.314*y,0.80,0.026,AQUA)
	for i in 14:
		var a := TAU*i/14
		box(Vector3(cos(a)*0.505,0.284,sin(a)*0.505),Vector3(0.55,0.05,0.123),
			SILVER if i%2 else STEEL,Vector3(18,-rad_to_deg(a)-12,0))
	_disc(Vector3.UP*0.31,0.26,0.13,STEEL)
	_disc(Vector3.UP*0.39,0.165,0.045,OCHRE)
	_disc(Vector3.UP*0.419,0.08,0.02,AQUA)
	_disc(Vector3.DOWN*0.295,0.63,0.16,INK)
	_ring(Vector3.DOWN*0.37,0.46,0.04,AQUA)
	for i in 8:
		var a := i*TAU/8
		box(Vector3(cos(a),0,sin(a)),Vector3(0.06,0.41,0.16),INK,Vector3(0,-rad_to_deg(a),0))


func attach(rig: Node3D) -> void:
	var body = rig.bodies[0]
	for p in rig.stock.parts:
		holder = HullPanel.new()
		body.add_child(holder)
		holder.position = p.at-body.pivot
		rig.visuals.append(holder)
		_part(p)


func _part(p: Dictionary) -> void:
	var d: Vector3 = p.size
	var s: int = p.side
	var o := Vector3.ZERO
	match p.style:
		"fan":
			_fan()
		"deck","rail","end":
			for i in 4:
				var axis := Vector3.BACK if p.style=="deck" else Vector3.UP
				box(axis*d*((i-1.5)*0.25),d*(Vector3.ONE-axis*0.77),OAK.lightened(i%2*0.11))
			for sign_x in [-1,1]:
				var bar := Vector3(sign_x*0.59,0,0)
				var size := Vector3(0.08,d.y+0.028,d.z+0.026)
				if p.style=="end":
					bar = Vector3(0,0,sign_x*0.26)
					size = Vector3(d.x+0.026,d.y+0.028,0.08)
				box(bar,size,STEEL)
		"grip":
			box(o,d,OAK)
			box(Vector3.RIGHT*0.31,Vector3(0.245,0.09,0.09),INK)
		"axle","frame","keel":
			box(o,d,STEEL)
			box(Vector3.DOWN*d.y*0.46,d*Vector3(0.84,0.19,0.8),INK)
		"wheel":
			_disc(o,d.x*0.5,d.z,RUBBER,true)
			holder.get_child(-1).set_meta("tyre",true)
			_disc(Vector3.BACK*s*d.z*0.38,d.x*0.35,d.z*0.29,SILVER,true)
			_disc(Vector3.BACK*s*d.z*0.54,d.x*0.28,d.z*0.05,INK,true)
			for i in 5:
				box(Vector3.BACK*s*d.z*0.59,Vector3(d.x*0.54,0.031,0.025),STEEL,Vector3(0,0,i*36))
			_disc(Vector3.BACK*s*d.z*0.63,d.x*0.112,0.05,OCHRE,true)
		"door":
			box(o,d,OCHRE)
			box(Vector3(0,-0.117,s*0.091),Vector3(2.16,0.101,0.018),INK)
			box(Vector3(-0.65,0.11,s*0.099),Vector3(0.26,0.045,0.03),SILVER)
			for i in 3:
				box(Vector3(0.52+i*0.133,-0.10,s*0.107),Vector3(0.065,0.17,0.02),IVORY,Vector3(0,0,-17))
		"hood":
			_shell(d,OCHRE,0.95)
			for z in [-1,1]:
				box(Vector3(0,d.y*0.49,z*0.22),Vector3(d.x*0.9,0.027,0.23),INK)
				box(Vector3(0,-0.08,z*0.92),Vector3(d.x*0.99,0.142,0.07),OCHRE)
		"window":
			box(o,d,GLASS)
			for x in [-1,0,1]:
				box(Vector3(0.816*x,0,0),Vector3(0.068,0.49,0.12),INK)
		"screen":
			box(o,Vector3(0.06,0.53,1.7),GLASS,Vector3(0,0,24*s))
			for z in [-1,1]:
				box(Vector3(0,0,z*0.84),Vector3(0.103,0.56,0.09),OCHRE,Vector3(0,0,24*s))
		"roof":
			_shell(d,OCHRE,0.92)
			for z in [-1,1]:
				box(Vector3(0,d.y*0.49,z*0.22),Vector3(1.8,0.02,0.23),INK)
		"bumper":
			box(o,d,INK)
			for z in [-1,1]:
				box(Vector3(0.135*s,0.11,z*0.63),Vector3(0.043,0.102,0.44),AQUA if s>0 else RED)
			for y in 3:
				box(Vector3(0.135*s,y*0.076-0.091,0),Vector3(0.03,0.025,0.66),STEEL)
		"glass":
			_shell(d,GLASS,0.61,-0.22)
			box(Vector3(-0.22,0.45,0),Vector3(1.16,0.052,0.96),IVORY)
			for z in [-1,1]:
				box(Vector3(-0.69,0,z*0.669),Vector3(0.088,0.97,0.07),INK,Vector3(-20*z,0,0))
		"spine","aft","bow":
			_shell(d,IVORY,0.8)
			for z in [-1,1]:
				box(Vector3(0,d.y*0.497,z*0.202),Vector3(0.75*d.x,0.033,0.146),OCHRE)
			if p.style=="spine":
				for x in 6:
					box(Vector3(x*0.166-0.415,0.36,0),Vector3(0.069,0.059,0.81),INK)
			else:
				var sign_x := 1 if p.style=="bow" else -1
				box(Vector3(d.x*0.47*sign_x,0,0),Vector3(0.09,0.24,1.03),INK)
				box(Vector3(d.x*0.51*sign_x,0,0),Vector3(0.063,0.076,0.89),AQUA if sign_x>0 else RED)
		"leg","pad":
			box(o,d,INK)
			box(o,d*Vector3(1.05,0.5,1.06),SILVER if p.style=="leg" else OCHRE)
		"pylon","flank":
			box(o,d,STEEL)
			box(Vector3.UP*d.y*0.37,d*Vector3(0.82,0.32,1.03),OCHRE)
			if p.style=="flank":
				for i in 5:
					box(Vector3(0.33*i-0.66,0,s*0.16),Vector3(0.2,0.34,0.06),IVORY,Vector3(0,0,-18))
		"fin":
			_shell(d,OCHRE,0.7,-0.22)
			box(Vector3(-0.21,0.424,0),Vector3(0.56,0.047,0.13),INK)

# Detailed display stays on the root panel through any exterior split.
# One visual group per functional module, independent of cell count.
var rack: Node3D
var bays := []
var straps := []


func fit_payload(rig: Node3D) -> void:
	bays.clear()
	straps.clear()
	rack = Node3D.new()
	rig.visuals[0].add_child(rack)
	holder = rack
	if rig.stock.parts[0].style=="deck":
		# The retained pallet compresses between the deck and the crate.
		rack.position = Vector3(0.12,0.075,0)
		for s in [-1,1]:
			box(Vector3(0,0.5,s*0.17),Vector3(1.12,1.0,0.102),STEEL)
	else:
		var floor_y: float = 0.11 if rig.stock.parts[0].style=="frame" else -0.28
		for s in [-1,1]:
			box(Vector3(0,floor_y,s*0.55),Vector3(4,0.13,0.115),STEEL)
			box(Vector3(s*1.45,floor_y,0),Vector3(0.17,0.13,1.6),STEEL)
		for x in [-0.49,0.49]:
			box(Vector3(x,floor_y,0),Vector3(0.1,0.09,1.2),STEEL)
	for m in rig.payload.modules:
		var d: Vector3 = m.size
		var housing := Node3D.new()
		rig.visuals[0].add_child(housing)
		bays.append(housing)
		holder = housing
		var paint: Color = [Color("e66032"),Color("079c9a"),Color("247cdb"),OAK][m.type]
		box(Vector3.ZERO,d,paint)
		match m.type:
			0:
				for side in [-1,1]:
					box(Vector3(0,d.y*0.51,d.z*side*0.25),d*Vector3(0.87,0.22,0.32),STEEL)
					for j in 4:
						box(d*Vector3((j-1.5)*0.21,0.64,side*0.25),d*Vector3(0.095,0.08,0.30),SILVER)
			1:
				box(Vector3.UP*d.y*0.51,d*Vector3(1.02,0.12,1.02),INK)
				for side in [-1,1]:
					_disc(d*Vector3(0.21,0.64,side*0.31),d.x*0.08,d.y*0.16,RED if side>0 else AQUA)
			2:
				_disc(d*Vector3(0.27,0.59,0.20),d.x*0.11,d.y*0.19,SILVER)
			3:
				for j in 5:
					box(d*Vector3(0,0.5,0.20*(j-2)),d*Vector3(0.99,0.05,0.17),Color("d39853"))
		var belt := Node3D.new()
		rig.visuals[0].add_child(belt)
		straps.append(belt)
		belt.position = m.at
		holder = belt
		for side in [-1,1]:
			var x: float = side*d.x*0.34
			for z in [-1,1]:
				box(Vector3(x,0,z*d.z*0.5),Vector3(0.045,d.y*1.08,0.032),INK)
			if m.type>=2:
				box(Vector3(x,d.y*0.54,0),Vector3(0.045,0.028,d.z+0.03),INK)
			else:
				box(Vector3(x,-d.y*0.47,0),Vector3(0.07,0.05,d.z+0.11),SILVER)


func show_payload(rig: Node3D, cut: bool) -> void:
	var deck: bool = rig.stock.parts[0].style=="deck"
	rack.visible = cut or deck
	if deck:
		rack.scale.y = 0.085+rig.payload.modules[0].offset.y
	var root: Node3D = rig.visuals[0]
	for node in root.get_children():
		if node is MeshInstance3D:
			node.visible = not cut or deck
	for id in range(1,rig.visuals.size()):
		var shell: Node3D = rig.visuals[id]
		shell.visible = not cut or shell.get_parent()!=root.get_parent() or rig.stock.parts[id].style in [
			"wheel","axle","grip","fan","pylon","leg","pad","fin","bumper"]
	for i in bays.size():
		var m: Dictionary = rig.payload.modules[i]
		bays[i].visible = cut or deck
		bays[i].position = m.at+m.offset
		straps[i].visible = (cut or deck) and m.wear<1.0
		if m.damage>=1.0 and not bays[i].has_meta("failed"):
			bays[i].set_meta("failed",true)
			holder = bays[i]
			var d: Vector3 = m.size
			for angle in [-42,42]:
				box(Vector3.UP*d.y*0.8,Vector3(0.05,0.026,minf(d.x,d.z)),RED,Vector3(0,angle,0))
