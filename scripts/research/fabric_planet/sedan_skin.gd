extends RefCounted
const Paint = preload("ev_skin.gd")
const BodySheet = preload("door_panel.gd")


static func sample(u: float,v: float,p: Dictionary,kind: String) -> Vector3:
	var x: float = (u-0.5)*p.size.x
	var z: float = (v-0.5)*p.size.z
	if kind=="wing":
		var side: float = p.side
		var dx: float = x+p.center.x-signf(p.center.x)*2.26
		var low := 0.385
		if absf(dx)<0.51:
			low = 0.435+sqrt(0.51*0.51-dx*dx)
		var top := 1.30-0.11*pow(u*2-1,2)
		var bulge := 0.025+0.077*exp(-v*9.0)+0.03*sin(PI*v)-0.102*pow(v,6)
		return Vector3(x,lerpf(low,top,v)-p.center.y,side*bulge)
	var crown := (1.0-pow(v*2-1,4))
	if kind=="roof":
		return Vector3(x,0.072*crown*(1.0-pow(u*2-1,6))-0.046*pow(u*2-1,4),z)
	var run := u if p.center.x>0 else 1-u
	return Vector3(x,0.089*crown-0.13*pow(run,3)+0.017*exp(-pow((absf(z)-0.68)*19,2)),z)


static func shape(skin: Node3D,p: Dictionary,kind: String) -> BodySheet:
	var panel := BodySheet.new(skin,true,sample.bind(p,kind),0.0009 if kind=="roof" else 0.0008,p.key)
	panel.paint.set_shader_parameter("tint",Color("263849" if kind=="roof" else "f87526"))
	return panel


static func fit(skin: Node3D,p: Dictionary,cell: RefCounted) -> Shape3D:
	var key: String = p.key
	var normal := signf(p.center.x)
	var hull := ConvexPolygonShape3D.new()
	match p.style:
		"lamp":
			Paint.box(skin,Vector3.ZERO,p.size,"cbffff" if normal>0 else "fc2925")
		"wire":
			Paint.box(skin,Vector3.ZERO,p.size,"4edace")
		"deck":
			Paint.box(skin,Vector3.ZERO,p.size,"99613c")
			for x in [-0.24,0.24]:
				Paint.box(skin,Vector3(x,0,0),Vector3(0.04,0.568,1.14),"2f3848")
		"screen","frame":
			if key.begins_with("post") or p.style=="screen":
				var glass: bool = p.style=="screen"
				var a: Vector3 = Vector3(1.68*normal,1.33 if glass else 0.55,p.center.z)-p.center
				var mid := Vector3(a.x,1.33-p.center.y,0)
				var b: Vector3 = Vector3(1.23*normal,1.87,p.center.z)-p.center
				if not glass:
					Paint.box(skin,(a+mid)/2,Vector3(0.088,mid.y-a.y,0.11),"1e2b38")
				var span := b-mid
				var size := Vector3(span.length(),0.045 if glass else 0.096,p.size.z)
				var strip := Paint.box(skin,(b+mid)/2,size,"396581" if glass else "223344")
				strip.rotation.z = atan2(span.y,span.x)
				var points := PackedVector3Array()
				var faces := PackedVector3Array()
				for node in skin.get_children():
					for vertex in node.mesh.get_faces():
						faces.append(node.transform*vertex)
					for i in 8:
						points.append(node.transform*node.mesh.get_aabb().get_endpoint(i))
				hull.points = points
				hull.set_meta("faces",faces)
			elif key.begins_with("sill"):
				Paint.box(skin,Vector3.ZERO,p.size,"192839")
				Paint.box(skin,Vector3(0,-0.048,p.side*0.112),Vector3(3.46,0.032,0.055),"a9bec3")
				for x in [-0.78,0.78]:
					Paint.box(skin,Vector3(x,0.56,-p.side*0.444),Vector3(0.19,0.68,0.58),"263544").rotation.z = 0.20
					Paint.box(skin,Vector3(x-0.077,0.94,-p.side*0.444),Vector3(0.15,0.22,0.34),"36495d")
		"sheet":
			Paint.box(skin,Vector3.ZERO,p.size,"e76e24")
			Paint.box(skin,Vector3(normal*0.078,0.05,0),Vector3(0.025,0.32,2.16),"1b2836")
			for i in 4:
				Paint.box(skin,Vector3(normal*0.10,-0.05+i*0.061,0),Vector3(0.014,0.012,0.97),"6b808f")
			Paint.box(skin,Vector3(normal*0.12,0.04,0),Vector3(0.04,0.082,0.085),"ffb542",0.3).rotation.x=PI/4
	skin.prepare(cell,false)
	return hull if hull.points.size() else null
