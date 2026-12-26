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
	label.text += "\nPLANET-5    %s · %s    деревья %d    подлесок %d    камни %d" % [
		h.biome, h.soil, trees, page.size() - trees - stones, stones]


func run_checks() -> void:
	segments = 32
	for i in presets.size():
		index = i
		rebuild()
		await physics_frame
		await physics_frame
		print(label.text.get_slice("\n", 3))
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
