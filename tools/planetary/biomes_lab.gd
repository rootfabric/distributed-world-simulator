extends "terrain_lab.gd"
const Plants = preload("res://scripts/world/planetary/generation/planting.gd")
var objects: Node3D
var trunk: StaticBody3D
var meshes := {}


func _boot() -> void:
	presets[0] = ["earth", 62.4, 94.7, 0, "Сибирь", "687648"]
	presets[4] = ["earth", 23, 10, 0, "Сахара", "e6b675"]
	for name in ["spruce", "pine", "birch", "oak", "hazel", "rose", "woodland", "meadow", "prairie"]:
		meshes[name] = load("res://assets/earth/treegen/" + name + ".res")
	var rock := SphereMesh.new()
	rock.radial_segments = 7
	rock.rings = 3
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("807567")
	rock.material = mat
	meshes.stone = rock
	super._boot()


func patch_level(body, _requested: int) -> int:
	return Plants.level(body)


func populate(body, cell, patch, rotation) -> void:
	if objects != null:
		objects.free()
	objects = Node3D.new()
	root.add_child(objects)
	trunk = null
	var trees := 0
	var stones := 0
	var page := Plants.page(body, cell)
	var profile: Dictionary = profiles[(presets[index] if custom.is_empty() else custom)[0]]
	var volume := preload("res://scripts/world/planetary/generation/planet_volume.gd").new(body)
	if volume.focus(patch.origin, 64.0):
		page = page.filter(func(item): return not volume.window.has_point(item.point) or Plants.supported(item, volume))
	for item in page:
		var instance := MeshInstance3D.new()
		instance.mesh = meshes[item.kind]
		var pos: Vector3 = rotation * (item.point - patch.origin)
		var scale: Vector3 = item.size
		var frame := Basis(Vector3.UP, item.yaw)
		if item.kind == "stone":
			stones += 1
			pos.y += scale.y * 0.21
		if item.mode == "visual":
			objects.add_child(instance)
			instance.transform = Transform3D(frame.scaled_local(scale), pos)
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
		host.add_child(instance)
		host.position = pos
		instance.basis = frame.scaled_local(scale)
		objects.add_child(host)
	var h: Dictionary = body.sample(patch.origin.normalized()).layers.habitat
	label.text += "\nPLANET-6    %s · %s    деревья %d    подлесок %d    камни %d" % [
		h.biome, h.soil, trees, page.size() - trees - stones, stones]
	var mix := PackedStringArray()
	for zone in h.weights:
		if h.weights[zone] >= 0.01:
			mix.append("%s %.0f%%" % [zone, 100 * h.weights[zone]])
	label.text += "\nСвет %.0f%%    опора корней %.0f%%    %s" % [100 * h.light, 100 * h.roots, " · ".join(mix)]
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
			var h: Dictionary = body.sample(patch.origin + patch.vertices[idx]).layers.habitat
			var tint := Color.BLACK
			if h.weights.is_empty():
				tint = Color("597989") if h.biome == "water" else Color("92877e")
			for zone in h.weights:
				tint += PALETTE[zone] * h.weights[zone]
			tint.a = 1
			samples.append(tint.lerp(Color("756c60"), h.scree * 0.7))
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
		if (trunk != null) != (i in [0, 2, 5]):
			push_error("Unexpected forest " + str(i))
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
