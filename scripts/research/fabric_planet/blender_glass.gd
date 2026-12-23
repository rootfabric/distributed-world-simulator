extends "crash_panel.gd"
## A pane keeps the impact in undeformed material coordinates, even when loose.
const Film = preload("blender_glass.gdshader")


static func material(cage := false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Film
	mat.set_shader_parameter("bent",cage)
	return mat


static func mark(mat: ShaderMaterial,p: Vector3,n: Vector3,work: float) -> void:
	var centers: Array = mat.get_meta("centers",[])
	var axes: Array = mat.get_meta("axes",[])
	if centers.size()==4:
		centers.pop_front()
		axes.pop_front()
	centers.append(Vector4(p.x,p.y,p.z,clampf(0.12+work*0.003,0.12,0.39)))
	axes.append(n.normalized())
	mat.set_meta("centers",centers)
	mat.set_meta("axes",axes)
	mat.set_shader_parameter("marks",PackedVector4Array(centers))
	mat.set_shader_parameter("axes",PackedVector3Array(axes))
	mat.set_shader_parameter("count",centers.size())


# Project a direct hit or transmitted load onto the nearest triangle.
# The barycentric weights carry the point back to the source mesh.
static func anchor(at: Vector3,faces: PackedVector3Array,rest: PackedVector3Array) -> Dictionary:
	var nearest := INF
	var result := {}
	for i in range(0,faces.size(),3):
		var a := faces[i]
		var b := faces[i+1]
		var c := faces[i+2]
		if (b-a).cross(c-a).length_squared()<1e-18:
			continue
		var weights := Geometry3D.get_triangle_barycentric_coords(at,a,b,c)
		if weights.x<0 or weights.y<0 or weights.z<0:
			var p := Geometry3D.get_closest_point_to_segment(at,a,b)
			var q := Geometry3D.get_closest_point_to_segment(at,b,c)
			var r := Geometry3D.get_closest_point_to_segment(at,c,a)
			if at.distance_squared_to(q)<at.distance_squared_to(p):
				p = q
			if at.distance_squared_to(r)<at.distance_squared_to(p):
				p = r
			weights = Geometry3D.get_triangle_barycentric_coords(p,a,b,c)
		var d := at.distance_squared_to(a*weights.x+b*weights.y+c*weights.z)
		if d<nearest:
			nearest = d
			result = {"point":rest[i]*weights.x+rest[i+1]*weights.y+rest[i+2]*weights.z,
				"axis":(rest[i+1]-rest[i]).cross(rest[i+2]-rest[i]).normalized()}
	return result


func crack(_part: Dictionary) -> void:
	# The vehicle reports the actual hit after propagating the load to the seals.
	set_meta("cracked",true)


func install(cell: RefCounted) -> void:
	var mat := material(true)
	mat.set_shader_parameter("part_axes",Basis.IDENTITY)
	mat.set_shader_parameter("part_origin",Vector3.ZERO)
	mat.set_shader_parameter("extent",cell.size)
	mat.set_shader_parameter("heat_scale",1.0/maxf(0.05,cell.size.length()*0.23))
	paints[0] = mat
	get_child(0).material_override = mat
	apply_cage(cell,false)
