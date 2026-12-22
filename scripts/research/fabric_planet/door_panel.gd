extends RefCounted
const Surface = preload("shell_surface.gd")
const ShellMesh = preload("shell_mesh.gd")
const Patch = preload("sheet_patch.gd")
const Finish = preload("shell_finish.gdshader")
var sheet: Surface
var patches: Array[Patch] = []
var paint := ShaderMaterial.new()
var outer: bool
var bakes := 0
static var templates := {}


static func sample(u: float,v: float,exterior: bool) -> Vector3:
	var x := 0.035+1.57*u
	var y := 0.28+0.84*v+0.034*u*v
	var z := -0.088-0.018*sin(u*PI)*sin(v*PI)
	if exterior:
		var shoulder := 0.044*smoothstep(0.77,0.90,v)-0.054*smoothstep(0.90,1.0,v)
		z = 0.091+0.072*sin(v*PI)*sin(u*PI)+shoulder
		z -= 0.016*exp(-pow((v-0.18)*28,2))
	return Vector3(x,y,z)


func _init(body: Node3D,exterior: bool,sampler := Callable(),gauge := 0.0,key := "") -> void:
	outer = exterior
	sheet = Surface.new(sampler if sampler.is_valid() else sample.bind(outer),"steel",gauge if gauge>0 else (0.0009 if outer else 0.0008))
	paint.shader = Finish
	paint.set_shader_parameter("tint",Color("f87526" if outer else "56798a"))
	for id in Surface.COUNT:
		var at := Vector2i(id%Surface.COLS,id/Surface.COLS)*Surface.SIDE
		patches.append(Patch.new(body,at,paint))
	# Mesh resources and packed faces are immutable until a patch is
	# replaced. Damage, paint, attachments and transforms are per instance.
	if key!="" and templates.has(key):
		for id in patches.size():
			var patch := patches[id]
			var template: Dictionary = templates[key][id]
			patch.model.mesh = template.mesh
			patch.faces = template.faces
			patch.bounds = template.bounds
		sheet.dirty.clear()
	else:
		flush()
		if key!="":
			templates[key] = []
			for patch in patches:
				templates[key].append({"mesh":patch.model.mesh,"faces":patch.faces,"bounds":patch.bounds})
	bakes = 0


func flush() -> void:
	for id in sheet.dirty:
		ShellMesh.rebuild(sheet,patches[id])
	if sheet.dirty:
		bakes += 1
	sheet.dirty.clear()


func hit(origin: Vector3,dir: Vector3,limit: float) -> Dictionary:
	var best := limit
	var result := {}
	for patch in patches:
		if not patch.faces or patch.bounds.intersects_ray(origin,dir)==null:
			continue
		var f := patch.faces
		for i in range(0,f.size(),3):
			var p = Geometry3D.ray_intersects_triangle(origin,dir,f[i],f[i+1],f[i+2])
			if p==null:
				continue
			var distance := origin.distance_to(p)
			if distance<best:
				best = distance
				result = {"part":"outer" if outer else "inner","point":p,"distance":best}
	return result


func set_visible(on: bool) -> void:
	for patch in patches:
		patch.model.visible = on


func proxy_shapes(free_body: RigidBody3D) -> void:
	# Approximate only the live material after release. Leave the window clear.
	for patch in patches:
		if not patch.faces:
			continue
		var bounds := AABB(patch.faces[0],Vector3.ZERO)
		for point in patch.faces:
			bounds = bounds.expand(point)
		var col := CollisionShape3D.new()
		col.shape = BoxShape3D.new()
		col.shape.size = bounds.size.max(Vector3.ONE*0.012)
		col.position = bounds.get_center()
		free_body.add_child(col)


# Limit the two skins to their respective sides of the cavity. Only
# revisit the rib strip when it moves, and the active impact otherwise.
func constrain(depth: float,rib: bool,moved: bool) -> void:
	var side := 1.0 if outer else -1.0
	var points := sheet.spring.keys()
	if moved:
		for row in range(9,15):
			for x in Surface.W:
				points.append(row*Surface.W+x)
	for i in points:
		var p := sheet.pos[i]
		var stop := 0.002*side
		if rib and absf(p.y-0.69)<0.079:
			stop = 0.012+depth*sin(PI*clampf((p.x-0.03)/1.58,0,1))+0.031*side
		var z := sheet.rest[i].z+sheet.plastic[i].z
		if (z-stop)*side<0 or (p.z-stop)*side<0:
			sheet.plastic[i].z = side*maxf(side*z,side*stop)-sheet.rest[i].z
			sheet.spring.erase(i)
			sheet._move(i)


func latch_pinched() -> bool:
	# Permanent displacement of surviving sheet near the latch linkage.
	for row in range(16,22):
		for x in range(53,Surface.NX):
			var cell := row*Surface.NX+x
			if sheet.live[cell] and absf(sheet.plastic[Surface.vertex(cell)].z)>0.069:
				return true
	return false
