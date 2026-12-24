extends SceneTree
## Check actual rendered and collidable triangles, including those shared by tiles.
const Lab = preload("res://scripts/research/surface_cave/expedition.gd")
var lab := Lab.new()
var failed := false


func _initialize() -> void:
	call_deferred("_run")


func audit(label: String) -> void:
	var count := {}
	var direction := {}
	var normals := {}
	var tints := {}
	var bad_tints := 0
	var bad_normals := 0
	var mismatch := 0
	var horizon := lab.terrain.get_node("EarthHorizon")
	var center := lab.terrain.field.center
	var outer := Lab.Field.HALF_WIDTH + 2.0 + 0.5 * 16 * 16
	for surface in lab.terrain.tiles.values() + lab.terrain.proxies.values() + [horizon]:
		var mesh: ArrayMesh = surface.mesh
		var arrays := mesh.surface_get_arrays(0)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var ns: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if surface != horizon:
			var collision: ConcavePolygonShape3D = surface.get_child(0).get_child(0).shape
			if collision.get_faces() != mesh.get_faces():
				mismatch += 1
		for i in points.size():
			var p := points[i]
			if not ns[i].is_normalized() or (normals.has(p) and ns[i].distance_to(normals[p]) > 0.001):
				bad_normals += 1
			normals[p] = ns[i]
			if tints.has(p) and colors[i] != tints[p]:
				bad_tints += 1
			tints[p] = colors[i]
		for k in range(0, ids.size(), 3):
			for i in 3:
				var a := points[ids[k + i]]
				var b := points[ids[k + (i + 1) % 3]]
				# Only the sky-facing outside edge of the last visual ring is open.
				if (absf(a.x - center.x) == outer and a.x == b.x) or (absf(a.z - center.z) == outer and a.z == b.z):
					continue
				var edge := [a, b] if a < b else [b, a]
				count[edge] = count.get(edge, 0) + 1
				direction[edge] = direction.get(edge, 0) + (1 if a < b else -1)
	var open := 0
	var flipped := 0
	for edge in count:
		if count[edge] != 2:
			open += 1
		elif direction[edge] != 0:
			flipped += 1
	print(label, " edges=", count.size(), " unpaired=", open, " winding=", flipped,
		" normals=", bad_normals, " tints=", bad_tints, " collision=", mismatch)
	if count.size() == 0 or open + flipped + bad_normals + bad_tints + mismatch > 0:
		failed = true


func _run() -> void:
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	audit("initial")
	lab.player.position = Vector3(0, -0.7, 0)
	lab.player.rotation.y = -PI / 2
	var edited := 0
	for pitch in [0.0, -0.22, 0.25, 0.08]:
		lab.eye.rotation.x = pitch
		for yaw in [0.0, 0.19, -0.19, 0.3, -0.3]:
			lab.player.rotation.y = -PI / 2 + yaw
			var result := lab.use_tool(false)
			if result.has("changed"):
				edited += 1
			await physics_frame
			await physics_frame
	print("cuts=", edited, " units=", lab.terrain.field.stock)
	audit("excavated")
	var fills := 0
	lab.eye.rotation.x = 0
	for yaw in [0.15, -0.13, 0.22, -0.23, 0.0]:
		lab.player.rotation.y = -PI / 2 + yaw
		if lab.use_tool(true).has("changed"):
			fills += 1
		await physics_frame
		await physics_frame
	print("fills=", fills)
	audit("filled")
	# Dig through the opposite side of the z=0 tile boundary to exceed 44.5 m³.
	for pitch in [-0.17, 0.21, 0.0, 0.36, -0.38]:
		lab.eye.rotation.x = pitch
		for yaw in [0.0, 0.21, -0.21, 0.36, -0.36]:
			lab.player.rotation.y = PI / 2 + yaw
			lab.use_tool(false)
			await physics_frame
			await physics_frame
	var volume := lab.terrain.field.stock * Lab.Field.CELL_VOLUME
	print("volume_m3=", volume)
	audit("extended")
	if failed or edited < 5 or fills < 1 or volume < 44.5:
		quit(1)
		return
	print("CAVE_SEAMS_PASS")
	quit(0)
