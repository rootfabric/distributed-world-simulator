extends Node3D
const BEND_SHADER := preload("crash_cage.gdshader")
var paints := []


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
		mat.set_shader_parameter("extent",cell.size)
		mat.set_shader_parameter("heat_scale",1.0/maxf(0.05,cell.size.length()*0.23))
		if mesh.mesh is BoxMesh:
			mesh.mesh.subdivide_width = 6
			mesh.mesh.subdivide_depth = 6
			mesh.mesh.subdivide_height = 6
		mesh.extra_cull_margin = 2.0
		mesh.material_override = mat
		paints.append(mat)
	apply_cage(cell,heat)


func apply_cage(cell: RefCounted, heat: bool) -> void:
	for mat in paints:
		mat.set_shader_parameter("heat",heat)
		mat.set_shader_parameter("compression",cell.compression)
		mat.set_shader_parameter("delta",cell.offsets)
		mat.set_shader_parameter("shift",cell.shift)


func apply_spring(compression: Vector3) -> void:
	for mat in paints:
		mat.set_shader_parameter("compression",compression)
