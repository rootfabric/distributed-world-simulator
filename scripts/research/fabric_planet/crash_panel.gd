extends Node3D
const BEND_SHADER := preload("crash_cage.gdshader")
var paints := []
var rim_paints := []


func prepare(cell: RefCounted, heat: bool) -> void:
	for mesh in get_children():
		if not mesh is MeshInstance3D:
			continue
		var base: StandardMaterial3D = mesh.material_override
		var mat := ShaderMaterial.new()
		mat.shader = BEND_SHADER
		mat.set_shader_parameter("paint",base.albedo_color)
		mat.set_shader_parameter("glow",base.emission_energy_multiplier if base.emission_enabled else 0.0)
		mat.set_shader_parameter("part_axes",mesh.basis)
		mat.set_shader_parameter("part_origin",mesh.position)
		var rim: bool = not cell.tyre.is_empty() and not mesh.has_meta("tyre")
		var extent: Vector3 = cell.size*cell.RIM_SCALE if rim else cell.size
		mat.set_shader_parameter("extent",extent)
		mat.set_shader_parameter("heat_scale",1.0/maxf(0.05,extent.length()*(0.07 if rim else 0.23)))
		if mesh.mesh is BoxMesh:
			mesh.mesh.subdivide_width = 6
			mesh.mesh.subdivide_depth = 6
			mesh.mesh.subdivide_height = 6
		mesh.extra_cull_margin = 2.0
		mesh.material_override = mat
		if rim:
			rim_paints.append(mat)
		else:
			paints.append(mat)
	apply_cage(cell,heat)


func apply_cage(cell: RefCounted, heat: bool) -> void:
	if rim_paints:
		var grid: PackedVector3Array = cell.rim_offsets()
		for mat in rim_paints:
			mat.set_shader_parameter("heat",heat)
			mat.set_shader_parameter("delta",grid)
			mat.set_shader_parameter("shift",cell.shift+cell.spring*0.5)
	for mat in paints:
		mat.set_shader_parameter("heat",heat)
		mat.set_shader_parameter("compression",cell.compression)
		mat.set_shader_parameter("delta",cell.offsets)
		mat.set_shader_parameter("shift",cell.shift)


func place_rim(shift: Vector3) -> void:
	for mat in rim_paints:
		mat.set_shader_parameter("shift",shift)


func apply_spring(compression: Vector3) -> void:
	for mat in paints:
		mat.set_shader_parameter("compression",compression)


func crack(part: Dictionary) -> void:
	if has_meta("cracked"):
		return
	set_meta("cracked",true)
	var d: Vector3 = part.size
	var normal := d.min_axis_index()
	var a := (normal+1)%3
	var b := (normal+2)%3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("c5ffff")
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var lines := SurfaceTool.new()
	lines.begin(Mesh.PRIMITIVE_TRIANGLES)
	var up := Vector3.ZERO
	up[normal] = 1.0
	for side in [-1,1]:
		for j in 6:
			var x := Vector3.ZERO
			x[normal] = side*(d[normal]*0.5+0.004)
			for k in 3:
				var angle := j*TAU/6+(0.21 if k==1 else -0.12)
				var y := x
				y[a] += cos(angle)*0.15*d[a]
				y[b] += sin(angle)*0.15*d[b]
				var w := (y-x).cross(up).normalized()*0.006
				for vertex in [x-w,x+w,y-w,y-w,x+w,y+w]:
					lines.add_vertex(vertex)
				x = y
	var line := MeshInstance3D.new()
	line.mesh = lines.commit()
	line.material_override = mat
	add_child(line)
