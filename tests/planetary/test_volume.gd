extends SceneTree
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Volume = preload("res://scripts/world/planetary/generation/planet_volume.gd")
const Body = Layers.Generator
const Caves = Volume.Caves
var failures := 0


func check(value: bool, title: String) -> void:
	if not value:
		failures += 1
		push_error(title)


func _initialize() -> void:
	quit(1)
	run_tests()


func run_tests() -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var body := Layers.create(profiles.test_satellite)
	var volume := Volume.new(body)
	var cave := {}
	for i in 128:
		cave = Caves.preview(body, Vector3i(1, i, 350), body.cave_level())
		if not cave.is_empty():
			break
	var entry: Vector3 = cave.body_from_local * cave.geometry.first_entrance
	print("cave ", cave.id, " ", cave.geometry.type, " entry ", entry, " owners ", volume.owners(entry, 12).size())
	check(volume.focus(entry), "focus")
	print("active ", volume.active)
	check(volume.active.has(cave.id), "natural cave")
	check(volume.revision == 0 and volume.field.pages.is_empty(), "natural separation")
	var frame: Transform3D = cave.body_from_local
	var up := frame.basis.y
	var tunnel := Vector3.ZERO
	for page: Array in cave.geometry.pages.values():
		for mm: Vector3 in page:
			var v := frame * (mm * 0.001)
			if v.distance_to(entry) > 9 or volume.field.natural(v) > -2.5:
				continue
			if not volume.probe(v).solid and volume.probe(v + up * 2.2).solid:
				tunnel = v
				break
		if tunnel != Vector3.ZERO:
			break
	check(tunnel != Vector3.ZERO, "natural void below a solid roof")
	if tunnel == Vector3.ZERO:
		return
	var roof := tunnel + up * 2.2
	var old := volume.probe(roof)
	check(volume.dig(tunnel).is_empty(), "digging air")
	var path := "user://planet4_check_%d_%d.json" % [OS.get_process_id(), Time.get_ticks_usec()]
	check(volume.save_checked(path), "write snapshot")
	var change := volume.dig(roof)
	check(change.revision == 1 and not volume.probe(roof).solid, "dig removes support")
	check(volume.dig(roof).is_empty(), "duplicate")
	check(volume.save_checked(path) and FileAccess.file_exists(path + ".bak"), "verified backup")
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var previous: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path + ".bak"))
	check(previous.revision == 0 and previous.edits_mm.is_empty() and data.revision == 1, "previous generation")
	for suffix in ["", ".bak"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	check(data.edits_mm.size() == 1 and volume.field.pages.size() == 1, "only edits saved")
	var peer := Volume.new(Layers.create(profiles.test_satellite))
	check(peer.restore(data) and peer.focus(entry + up), "peer rejoin")
	check(peer.active.has(cave.id) and volume.probe(tunnel) == peer.probe(tunnel), "neighbour cave")
	check(peer.probe(roof) == volume.probe(roof), "restored edit")
	var corrupt := data.duplicate(true)
	corrupt.edits_mm[0][0] += 0.5
	check(not peer.restore(corrupt) and peer.revision == 1 and not peer.probe(roof).solid, "atomic rejection")
	var other := Volume.new(Layers.create(profiles.moon))
	check(not other.restore(data), "profile isolation")
	var triangles := 0
	for key in change.dirty:
		var a := volume.tile(key)
		var b := peer.tile(key)
		if a.is_empty() or b.is_empty():
			continue
		check(a.vertices == b.vertices and a.indices == b.indices, "shared tile")
		triangles += a.indices.size() / 3
	check(triangles > 0, "excavation surface")
	print("dug ", old.material, " depth=", old.depth_m, " triangles=", triangles)
	check(volume.focus(-entry) and volume.active.get(cave.id) == null, "eviction")
	check(volume.probe(roof).is_empty() and volume.focus(entry) and not volume.probe(roof).solid, "return")
	check_seams(profiles)
	check_types(profiles)
	if failures == 0:
		print("PLANET_VOLUME_PASS")
		quit(0)


func check_types(profiles: Dictionary) -> void:
	for name in ["earth", "moon", "test_planet", "test_satellite"]:
		var body := Layers.create(profiles[name])
		var found := {}
		for i in 640:
			var up := Body.direction(i % 157 - 78, 137.51 * i)
			var level := body.cave_level()
			var r: Dictionary = body.generate_cell(Body.address(up, level), level).layers
			var g: Dictionary = r.geology
			check(g.cover_m >= 0 and g.fractured_m > 0, "layer thickness")
			if not r.geography.land:
				check(r.caves.instances.is_empty() and g.p_cave == 0, "submerged")
			for item in r.caves.instances:
				found[item.type] = true
				check(g.weights[item.type] > 0, "eligibility")
				if r.climate.source == "airless":
					check(item.type in Layers.Geology.DRY_TYPES, "dry mechanisms only")
				if item.type.begins_with("karst"):
					check(g.bedrock == "limestone" and r.climate.moisture > 0.15, "wet carbonate")
				if item.type == "lava_tube":
					check(g.bedrock == "basalt", "volcanic")
		print(name, " ", found.keys())
		check(found.size() >= 2, "regional variety " + name)


func check_seams(profiles: Dictionary) -> void:
	var body := Layers.create(profiles.test_planet)
	var v := Volume.new(body)
	var n := Vector3(1, 1, 0).normalized()
	var centre := n * (body.radius_m() + body.terrain.height(n))
	var faces := {}
	for cell in v.owners(centre, 12.0):
		faces[cell.x] = true
	check(faces.has(0) and faces.has(2), "both owners at cube edge")
	# Z=0 is a shared boundary of two 16 m pages and of two surface-net tiles.
	check(v.focus(centre), "boundary focus")
	var point := centre - 2.0 * n
	var edit := v.dig(point)
	check(not edit.is_empty(), "page edge dig")
	var touched := {}
	for key in edit.dirty:
		touched[key.z] = true
	check(touched.has(-1) and touched.has(0), "dirty tiles on both sides")
	var shared := {}
	for key in edit.dirty:
		var tile := v.tile(key)
		for vertex in tile.vertices:
			var global: Vector3 = tile.origin + vertex
			if absf(global.z) > 0.26:
				continue
			var k := (global * 100000.0).round()
			shared[k] = int(shared.get(k, 0)) | (1 if key.z < 0 else 2)
	check(shared.values().has(3), "shared vertex across page seam")
	var protected_body := Layers.create(profiles.earth)
	var pad := Layers.EarthMap.direction(0, 0)
	var earth := Volume.new(protected_body)
	var floor_point := pad * (protected_body.radius_m() + protected_body.terrain.height(pad))
	check(earth.focus(floor_point) and earth.active.is_empty(), "protected ground")
	check(earth.dig(floor_point - pad * 0.5).is_empty(), "pad edits rejected")
