extends RefCounted
## The same current triangles drive the renderer, static collider and ray hits.
const Surface = preload("shell_surface.gd")
const Patch = preload("sheet_patch.gd")
const Paint = preload("ev_skin.gd")
const SIDE := Surface.SIDE
const STEP := SIDE+1


static func _normal(sheet: Surface,i: int) -> Vector3:
	var grid := sheet.pos
	var x := i%Surface.W
	var y := i/Surface.W
	var a := grid[i+int(x<Surface.NX)]-grid[i-int(x>0)]
	var b := grid[i+Surface.W*int(y<Surface.NY)]-grid[i-Surface.W*int(y>0)]
	return a.cross(b).normalized()


static func rebuild(sheet: Surface,patch: Patch) -> void:
	var pts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var grid := sheet.pos
	for local in STEP*STEP:
		var x := patch.origin.x+local%STEP
		var y := patch.origin.y+local/STEP
		var i := x+y*Surface.W
		pts.append(grid[i])
		normals.append(_normal(sheet,i))
		var edge := 0.0
		for cy in range(maxi(0,y-1),mini(y+1,Surface.NY)):
			for cx in range(maxi(0,x-1),mini(x+1,Surface.NX)):
				if not sheet.live[cy*Surface.NX+cx]:
					edge = 1.0
		colors.append(Color(minf(sheet.work[i]/sheet.material.tear,1),sheet.plastic[i].length(),edge))
	for y in SIDE:
		for x in SIDE:
			var cell := patch.origin.x+x+(patch.origin.y+y)*Surface.NX
			if not sheet.live[cell]:
				continue
			var i := x+y*STEP
			indices.append_array(PackedInt32Array([i,i+STEP,i+1,i+1,i+STEP,i+STEP+1]))
	patch.publish(pts,normals,colors,indices)


static func piece_for(sheet: Surface,paint: ShaderMaterial,group: Dictionary) -> RigidBody3D:
	# One dynamic body per island. Small oriented boxes preserve the arch.
	var moments := Vector3.ZERO
	var blocks := {}
	for c in group.cells:
		var i := Surface.vertex(c)
		var p := sheet.pos
		moments += (p[i]+p[i+1]+p[i+Surface.W]+p[i+Surface.W+1])*0.25*sheet.kg[c]
		var id: int = (c%Surface.NX)/4+(c/Surface.NX)/4*(Surface.NX/4)
		if not blocks.has(id):
			blocks[id] = []
		blocks[id].append(c)
	var center: Vector3 = moments/group.mass
	var piece := RigidBody3D.new()
	piece.mass = group.mass
	piece.position = center
	piece.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	piece.center_of_mass = Vector3.ZERO
	piece.continuous_cd = true
	piece.angular_damp = 1.8
	piece.linear_damp = 0.5
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var remap := {}
	for cells in blocks.values():
		var start := indices.size()
		for c in cells:
			var i := Surface.vertex(c)
			for k: int in [i,i+Surface.W,i+1,i+1,i+Surface.W,i+Surface.W+1]:
				if not remap.has(k):
					remap[k] = vertices.size()
					vertices.append(sheet.pos[k]-center)
					normals.append(_normal(sheet,k))
					colors.append(Color(minf(sheet.work[k]/sheet.material.tear,1),sheet.plastic[k].length(),0))
				indices.append(remap[k])
		var origin := vertices[indices[start]]
		var tangent := (vertices[indices[start+2]]-origin).normalized()
		var normal := tangent.cross(vertices[indices[start+1]]-origin).normalized()
		var axes := Basis(tangent,normal.cross(tangent),normal)
		if absf(axes.determinant())<0.99:
			axes = Basis.IDENTITY
		var inv := axes.transposed()
		var bounds := AABB(inv*origin,Vector3.ZERO)
		for k in range(start+1,indices.size()):
			bounds = bounds.expand(inv*vertices[indices[k]])
		var shape := CollisionShape3D.new()
		shape.shape = BoxShape3D.new()
		shape.shape.size = bounds.size.max(Vector3.ONE*0.012)
		shape.transform = Transform3D(axes,axes*bounds.get_center())
		piece.add_child(shape)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var skin := Paint.mesh(piece,mesh,Vector3.ZERO,"e27534")
	skin.material_override = paint
	return piece
