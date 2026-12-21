extends RefCounted
## One triangle stream for visual surface, ray picking and static collision.
const STONE := preload("rock_stone.gdshader")
var points := PackedVector3Array()
var normals := PackedVector3Array()
var masks := PackedColorArray()
var ids := PackedInt32Array()


func build(rock: RefCounted, members: Array, center := Vector3.ZERO, chip := false) -> void:
	var inside := {}
	if chip:
		for id in members:
			inside[id] = true
	for id in members:
		if not chip and rock.broken.has(id):
			continue
		var cell: Dictionary = rock.cells[id]
		var scar: float = rock.scars.get(id,0.0)/cell.limit
		for f in cell.faces:
			if f.other>=0 and (inside.has(f.other) if chip else not rock.broken.has(f.other)):
				continue
			var ring: PackedVector3Array = f.poly
			var mean := Vector3.ZERO
			for p in ring:
				mean += p
			mean /= ring.size()
			var prev := ring[-1]
			for p in ring:
				var length := prev.distance_to(p)
				if length>0.000001:
					var depth := (prev-mean).cross(p-mean).length()/length
					if depth>0.000001:
						# Godot front faces wind clockwise.
						points.append(mean-center)
						points.append(p-center)
						points.append(prev-center)
						ids.append(id)
						var tint := Color(float(f.other>=0),scar,0.0)
						masks.append(Color(tint.r,tint.g,minf(1,depth*3.0)))
						masks.append(tint)
						masks.append(tint)
						for j in 3:
							normals.append(f.normal)
				prev = p


func mesh(center := Vector3.ZERO) -> ArrayMesh:
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = points
	data[Mesh.ARRAY_NORMAL] = normals
	data[Mesh.ARRAY_COLOR] = masks
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data)
	var mat := ShaderMaterial.new()
	mat.shader = STONE
	mat.set_shader_parameter("origin",center)
	result.surface_set_material(0,mat)
	return result


func cast(from: Vector3, direction: Vector3) -> Dictionary:
	var hit := {}
	var best := INF
	for i in ids.size():
		if normals[i*3].dot(direction)>=0.0:
			continue
		var p = Geometry3D.ray_intersects_triangle(from,direction,
			points[i*3],points[i*3+1],points[i*3+2])
		if p!=null:
			var dist := from.distance_squared_to(p)
			if dist<best:
				best = dist
				hit = {"id":ids[i],"point":p,"normal":normals[3*i]}
	return hit
