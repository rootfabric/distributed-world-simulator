extends "terrain_lab.gd"
const Plants = preload("res://scripts/world/planetary/generation/planting.gd")
var objects: Node3D
var trunk: StaticBody3D
var meshes := {}
var show_objects := true
var show_crowns := true
var crowns: Node3D
var relief_range := 0.0


func _process(delta: float) -> bool:
	var pressed := Input.is_key_pressed(KEY_V)
	if pressed and not keys.get(KEY_V, false):
		show_objects = not show_objects
		if is_instance_valid(objects):
			objects.visible = show_objects
	keys[KEY_V] = pressed
	var toggle := Input.is_key_pressed(KEY_T)
	if toggle and not keys.get(KEY_T, false):
		show_crowns = not show_crowns
		if is_instance_valid(crowns):
			crowns.visible = show_crowns
	keys[KEY_T] = toggle
	return super._process(delta)


func _boot() -> void:
	presets[0] = ["earth", 62.4, 94.7, 0, "Сибирь", "687648"]
	presets[4] = ["earth", 23, 10, 0, "Сахара", "e6b675"]
	presets.append(["earth", 46.20129, 7.51139, 0, "Скальные уступы", "857f72"])
	presets.append(["earth", 62.40688, 94.71541, 0, "Лесной овраг", "687648"])
	presets.append(["earth", 23.00774, 10.00871, 0, "Барханы", "e6b675"])
	index = 0
	pitch = 0.47
	var catalog := preload("res://scripts/world/planetary/generation/forest.gd").catalog()
	if catalog.is_empty():
		quit(1)
		return
	for kind in catalog.models:
		meshes[kind] = load(catalog.models[kind].mesh)
		if not meshes[kind] is Mesh:
			push_error("Missing vegetation mesh " + kind)
			quit(1)
			return
	var rock := SphereMesh.new()
	rock.radial_segments = 7
	rock.rings = 3
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("807567")
	rock.material = mat
	meshes.stone = rock
	super._boot()


func rebuild() -> void:
	for profile in profiles.values():
		if not profile.terrain.has("local_relief"):
			profile.terrain.local_relief = 1.0
	super.rebuild()


func patch_level(body, _requested: int) -> int:
	return maxi(0, Plants.level(body) - 1)


func collect_pages(body, cell: Vector3i) -> Array:
	var page := []
	var volume := preload("res://scripts/world/planetary/generation/planet_volume.gd").new(body)
	var level := Plants.level(body)
	var side := 2 if level > 0 else 1
	for row in side:
		for col in side:
			var child := Vector3i(cell.x, cell.y * side + col, cell.z * side + row)
			var up := Layers.Generator.center(child, level)
			var origin: Vector3 = up * (body.radius_m() + body.terrain.height(up))
			var active := volume.focus(origin, 64.0)
			for item in Plants.page(body, child):
				if active and volume.window.has_point(item.point) and not Plants.supported(item, volume):
					continue
				page.append(item)
	return page


# Project the analytic root onto the actual displayed triangle at any mesh LOD.
func contact(point: Vector3, patch: Dictionary, cell: Vector3i, level: int) -> Vector3:
	var axis := cell.x >> 1
	var face := point / absf(point[axis])
	var u := ((face[(axis + 1) % 3] + 1) * 0.5 * (1 << level) - cell.y) * segments
	var v := ((face[(axis + 2) % 3] + 1) * 0.5 * (1 << level) - cell.z) * segments
	var x := clampi(floori(u), 0, segments - 1)
	var y := clampi(floori(v), 0, segments - 1)
	var a := y * (segments + 1) + x
	var b: Vector3 = patch.vertices[a + 1]
	var c: Vector3 = patch.vertices[a + segments + 1]
	var corner: Vector3 = patch.vertices[a if u + v - x - y <= 1 else a + segments + 2]
	var normal := (b - corner).cross(c - corner)
	var offset: Vector3 = point - patch.origin
	return offset + face * (normal.dot(corner - offset) / normal.dot(face))


func populate(body, cell, patch, rotation) -> void:
	if objects != null:
		objects.free()
	objects = Node3D.new()
	objects.visible = show_objects
	root.add_child(objects)
	crowns = Node3D.new()
	crowns.visible = show_crowns
	objects.add_child(crowns)
	var batches := {}
	trunk = null
	var trees := 0
	var stones := 0
	var page := collect_pages(body, cell)
	var profile: Dictionary = profiles[(presets[index] if custom.is_empty() else custom)[0]]
	for item in page:
		var pos: Vector3 = rotation * contact(item.point, patch, cell, patch_level(body, 0))
		var scale: Vector3 = item.size
		var frame := Basis(Vector3.UP, item.yaw)
		if item.kind == "stone":
			stones += 1
			pos.y += scale.y * 0.21
		var group := "trees" if item.mode == "trunk" else "other"
		if not batches.has(group):
			batches[group] = {}
		if not batches[group].has(item.kind):
			batches[group][item.kind] = []
		batches[group][item.kind].append(Transform3D(frame.scaled_local(scale), pos))
		if item.mode == "visual":
			continue
		var collider := CollisionShape3D.new()
		var host: PhysicsBody3D
		if item.mode == "trunk":
			trees += 1
			host = StaticBody3D.new()
			host.collision_layer = 2
			trunk = host
			var stem := CylinderShape3D.new()
			stem.height = scale.y * 0.63
			stem.radius = scale.y * 0.019
			collider.shape = stem
			collider.position.y = stem.height / 2
		else:
			var sphere := SphereShape3D.new()
			sphere.radius = scale.x / 2
			collider.shape = sphere
			if item.mode == "loose":
				var loose := RigidBody3D.new()
				loose.freeze = true
				loose.gravity_scale = profile.gravity_m_s2 / ProjectSettings.get_setting("physics/3d/default_gravity")
				loose.mass = 2600 * PI * pow(scale.x, 3) / 6
				host = loose
			else:
				host = StaticBody3D.new()
		host.add_child(collider)
		host.position = pos
		objects.add_child(host)
	for group in batches:
		for kind in batches[group]:
			var transforms: Array = batches[group][kind]
			var batch := MultiMesh.new()
			batch.transform_format = MultiMesh.TRANSFORM_3D
			batch.mesh = meshes[kind]
			batch.instance_count = transforms.size()
			for i in transforms.size():
				batch.set_instance_transform(i, transforms[i])
			var layer := MultiMeshInstance3D.new()
			layer.multimesh = batch
			(crowns if group == "trees" else objects).add_child(layer)
	var centre: Dictionary = body.sample(patch.origin.normalized()).layers
	var h: Dictionary = centre.habitat
	var low := INF
	var high := -INF
	for vertex in patch.vertices:
		var y: float = (rotation * vertex).y
		low = minf(low, y)
		high = maxf(high, y)
	label.text = label.text.replace("1–6  место", "1–6 места   7 скалы   8 овраг   9 пески")
	label.text += "\nPLANET-7    %s · %s    деревья %d    подлесок %d    камни %d" % [
		h.biome, h.soil, trees, page.size() - trees - stones, stones]
	var mix := PackedStringArray()
	for zone in h.weights:
		if h.weights[zone] >= 0.01:
			mix.append("%s %.0f%%" % [zone, 100 * h.weights[zone]])
	label.text += "\nСвет %.0f%%    опора корней %.0f%%    %s" % [100 * h.light, 100 * h.roots, " · ".join(mix)]
	relief_range = high - low
	label.text += "   Перепад %.1f м    V показать/скрыть объекты" % relief_range
	label.text += "\nПолог %.0f%%    опушка %.0f%%    поляна %.0f%%     T показать/скрыть деревья" % [
		100 * centre.forest.canopy, 100 * centre.forest.edge, 100 * centre.forest.glade]
	paint_ground(body, patch)


const PALETTE := {
	"ice": Color("d3e3eb"), "alpine": Color("918d80"), "tundra": Color("958357"),
	"desert": Color("dbb370"), "steppe": Color("aa9b51"), "taiga": Color("526640"),
	"temperate": Color("718446"), "tropical": Color("476f32")
}


func paint_ground(body, patch: Dictionary) -> void:
	# The same 9 x 9 samples drive all three display resolutions.
	var samples := PackedColorArray()
	var stride := segments >> 3
	for y in 9:
		for x in 9:
			var idx := (y * (segments + 1) + x) * stride
			var layers: Dictionary = body.sample(patch.origin + patch.vertices[idx]).layers
			var h: Dictionary = layers.habitat
			var tint := Color.BLACK
			if h.weights.is_empty():
				tint = Color("597989") if h.biome == "water" else Color("92877e")
			for zone in h.weights:
				tint += PALETTE[zone] * h.weights[zone]
			tint = tint.lerp(Color("9ba551"), layers.forest.glade * h.understory * 0.7)
			tint = tint.darkened(layers.forest.canopy * 0.32)
			tint.a = 1
			var rock: float = smoothstep(26, 58, layers.terrain.slope_deg) * (1 - layers.terrain.dune_weight)
			samples.append(tint.lerp(Color("756c60"), maxf(rock, h.scree * 0.7)))
	var colors := PackedColorArray()
	for y in segments + 1:
		for x in segments + 1:
			var u := x / float(stride)
			var v := y / float(stride)
			var i := mini(int(u), 7)
			var j := mini(int(v), 7)
			var k := j * 9 + i
			colors.append(samples[k].lerp(samples[k + 1], u - i).lerp(
				samples[k + 9].lerp(samples[k + 10], u - i), v - j))
	var arrays := surface.mesh.surface_get_arrays(0)
	arrays[Mesh.ARRAY_COLOR] = colors
	var painted := ArrayMesh.new()
	painted.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	surface.mesh = painted
	var mat := surface.material_override as StandardMaterial3D
	mat.albedo_color = Color.WHITE
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true


func run_checks() -> void:
	physics.collision_layer |= 4
	segments = 32
	for i in presets.size():
		index = i
		rebuild()
		await physics_frame
		await physics_frame
		print(label.text.get_slice("\n", 3), " ", label.text.get_slice("\n", 4))
		if surface.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR].size() != (segments + 1) * (segments + 1):
			quit(1)
			return
		if i >= 6:
			var sample_body := Layers.create(profiles.earth)
			var up := Layers.Generator.direction(presets[i][1], presets[i][2])
			var terrain: Dictionary = sample_body.sample(up).layers.terrain
			var field: String = ["outcrop_m", "ravine_m", "sand_crest_m"][i - 6]
			if terrain[field] < [9, 4, 1.5][i - 6]:
				push_error("Missing local form " + field)
				quit(1)
				return
		if i >= 6 and relief_range < [25, 4, 5][i - 6]:
			push_error("Missing relief " + str(i))
			quit(1)
			return
		if i < 6 and (trunk != null) != (i in [0, 2, 5]):
			push_error("Unexpected forest " + str(i))
			quit(1)
			return
		var faces := surface.mesh.get_faces()
		var middle := 3 * (segments * segments + segments)
		var centre_face := surface.basis * ((faces[middle] + faces[middle + 1] + faces[middle + 2]) / 3)
		var normal := surface.basis * (faces[middle + 2] - faces[middle]).cross(faces[middle + 1] - faces[middle]).normalized()
		var ground_ray := PhysicsRayQueryParameters3D.create(centre_face + normal * 0.1, centre_face - normal * 0.1, 4)
		var ground_hit := physics.get_world_3d().direct_space_state.intersect_ray(ground_ray)
		if ground_hit.get("collider") != physics or ground_hit.position.distance_to(centre_face) > 0.01:
			push_error("Ground collision " + str(i))
			quit(1)
			return
		if trunk != null:
			var centre := trunk.position + Vector3.UP
			var ray := PhysicsRayQueryParameters3D.create(centre - Vector3.RIGHT, centre + Vector3.RIGHT, 2)
			var hit := physics.get_world_3d().direct_space_state.intersect_ray(ray)
			if hit.get("collider") != trunk:
				push_error("Missing trunk collision")
				quit(1)
				return
	print("BIOMES_LAB_PASS")
	quit(0)
