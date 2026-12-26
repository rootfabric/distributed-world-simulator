extends SceneTree
## Headless checks for the surface cave stand generator and its voxel
## compatibility with the current simulation (EarthField, EarthVoxelPages,
## EarthExcavation pages/checksums/dig/replication).
## Run with double Godot:
##   godot...console.exe --headless --path <worktree> --script res://tests/research/caves/test_cave_generator.gd

const Catalog = preload("res://scripts/world/planetary/caves/cave_catalog.gd")
const Gen = preload("res://scripts/world/planetary/caves/cave_generator.gd")
const Vol = preload("res://scripts/research/caves/cave_volume.gd")
const CaveFieldScript = preload("res://scripts/research/caves/cave_field.gd")
const FastNet = preload("res://scripts/research/caves/fast_net.gd")
const Dig = preload("res://scripts/world/earth/earth_excavation.gd")
const Pages = preload("res://scripts/world/earth/earth_voxel_pages.gd")
const SurfaceNet = preload("res://scripts/research/surface_cave/adaptive_mesh.gd")

var failed := false


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)


func _initialize() -> void:
	call_deferred("_run")


static func trace_sdf(field, origin: Vector3, dir: Vector3, max_m: float) -> Vector3:
	var step := 0.25
	var d := 0.0
	while d <= max_m:
		var p := origin + dir * d
		if field.distance(p) <= 0.0:
			var lo := maxf(0.0, d - step)
			var hi := d
			for j in range(8):
				var mid := (lo + hi) * 0.5
				if field.distance(origin + dir * mid) > 0.0:
					lo = mid
				else:
					hi = mid
			return origin + dir * hi
		d += step
	return Vector3.INF


func _run() -> void:
	# 1. Catalog structure & parameter ranges.
	check(Catalog.IDS.size() == 10, "ten cave types in catalog")
	for id in Catalog.IDS:
		var spec: Dictionary = Catalog.TYPES[id]
		check(spec.has("title") and spec.has("origin") and spec.has("shape"), "catalog fields " + id)
		check(float(spec.len_min) < float(spec.len_def) and float(spec.len_def) < float(spec.len_max), "len range " + id)
		check(float(spec.size_min) < float(spec.size_def) and float(spec.size_def) < float(spec.size_max), "size range " + id)

	var gen = Gen.new()
	var surface_key := "drain 20260726"
	var probe_dig = Dig.new()
	probe_dig.map.relief = Dig.Relief.new(surface_key)
	var hf := func(x: float, z: float) -> float:
		return CaveFieldScript.surface_local_y_at(probe_dig.map, x, z)

	# 2. All types: determinism, seed sensitivity, u16 mm page validity, round-trip.
	for id in Catalog.IDS:
		var spec: Dictionary = Catalog.TYPES[id]
		var params := {
			"type": id, "length": spec.len_def, "size": spec.size_def, "branching": spec.branch_def,
			"seed": 777, "heading": 0.3, "origin_x": 60.0, "origin_z": -40.0, "height_fn": hf,
		}
		var r1: Dictionary = gen.generate(params)
		var r2: Dictionary = gen.generate(params)
		check(r1.pages == r2.pages and r1.stamps == r2.stamps, "deterministic pages " + id)
		var params3 := params.duplicate()
		params3["seed"] = 778
		var r3: Dictionary = gen.generate(params3)
		check(r1.pages != r3.pages, "seed changes layout " + id)

		var all_valid_u16 := true
		var all_roundtrip := true
		var total_pts := 0
		for k: Vector3i in r1.pages:
			var pts: Array = r1.pages[k]
			for mm: Vector3 in pts:
				total_pts += 1
				var loc := mm - Vector3(k) * 16000.0
				if loc.x < 0.0 or loc.y < 0.0 or loc.z < 0.0 or loc.x >= 16000.0 or loc.y >= 16000.0 or loc.z >= 16000.0:
					all_valid_u16 = false
				# Integer millimetres (no fractional mm in saved records).
				if absf(mm.x - roundf(mm.x)) > 0.0001 or absf(mm.y - roundf(mm.y)) > 0.0001 or absf(mm.z - roundf(mm.z)) > 0.0001:
					all_valid_u16 = false
			if Pages.decode(k, Pages.encode(k, pts)) != pts:
				all_roundtrip = false
		check(total_pts == int(r1.stamps) and all_valid_u16, "all cut centres fit local u16 mm pages " + id)
		check(all_roundtrip, "Pages.encode/decode exact on every page " + id)
		check(int(r1.entrance_count) >= 1, "surface entrances present " + id)

	# 3. Length and size scaling on two contrasting types.
	for tid in ["karst_dendritic", "lava_tube"]:
		var spec: Dictionary = Catalog.get_type(tid)
		var short_r: Dictionary = gen.generate({"type": tid, "length": float(spec.len_min), "size": float(spec.size_min), "seed": 55, "origin_x": 0.0, "origin_z": 0.0})
		var long_r: Dictionary = gen.generate({"type": tid, "length": float(spec.len_max), "size": float(spec.size_min), "seed": 55, "origin_x": 0.0, "origin_z": 0.0})
		var big_r: Dictionary = gen.generate({"type": tid, "length": float(spec.len_min), "size": float(spec.size_max), "seed": 55, "origin_x": 0.0, "origin_z": 0.0})
		check(float(long_r.main_length_m) > float(short_r.main_length_m) * 1.5, "length parameter increases main passage length " + tid)
		check(int(long_r.stamps) > int(short_r.stamps) * 2, "length parameter increases carved volume " + tid)
		check(int(big_r.stamps) > int(short_r.stamps), "size parameter increases carved cross-section " + tid)

	# 4. Interior field openness with exact simulation density formula (no meshing needed).
	# Build CaveField with exact natural() and compare against plain EarthField with identical cuts.
	for id in Catalog.IDS:
		var spec: Dictionary = Catalog.get_type(id)
		var r: Dictionary = gen.generate({"type": id, "length": spec.len_def, "size": spec.size_def, "branching": spec.branch_def, "seed": 4242, "origin_x": 60.0, "origin_z": -40.0, "height_fn": hf})
		var cf = CaveFieldScript.new()
		cf.map = probe_dig.map
		cf.fast_natural = false
		cf.cell = 0.5
		var dirty := {}
		for k: Vector3i in r.pages:
			for mm: Vector3 in r.pages[k]:
				cf.add_cut(mm, dirty)
		var hall_p: Vector3 = r.inside_hall_pos
		var largest_d := cf.distance(hall_p)
		check(largest_d > 0.0, "hall viewpoint inside cave is air " + id + " d=" + str(largest_d))

		# Compare exact SDF field against simulation EarthField at 300 random points.
		var ef = probe_dig.field
		var edirty := {}
		for k: Vector3i in r.pages:
			for mm: Vector3 in r.pages[k]:
				ef.add_cut(mm, edirty)
		var max_d_err := 0.0
		var b: AABB = r.bounds
		for i in range(300):
			var p := Vector3(randf_range(b.position.x, b.end.x), randf_range(b.position.y, b.end.y), randf_range(b.position.z, b.end.z))
			max_d_err = maxf(max_d_err, absf(cf.distance(p) - ef.distance(p)))
		check(max_d_err < 0.0001, "CaveField distance identical to EarthField " + id + " err=" + str(max_d_err))
		ef.cuts.clear()

	# 5. Native EarthExcavation persistence + join_frames/receive + dig on generated pages.
	# Use compact cave so production synchronous SurfaceNet rebuild runs fast in test.
	var small_params := {"type": "sea_cave", "length": 22.0, "size": 6.0, "seed": 99, "origin_x": 25.0, "origin_z": 50.0, "height_fn": hf}
	var sr: Dictionary = gen.generate(small_params)
	var folder := "user://cave_gen_test_%d" % OS.get_process_id()
	var abs_folder := ProjectSettings.globalize_path(folder)
	var sv = Vol.new()
	sv.use_fast_natural = false
	sv.mesh_cell = 0.25
	sv.field.cell = 0.25
	sv.prepare_field_for_rect(surface_key, sr.grid_rect, 20.0, 0.5)
	sv.use_fast_natural = false
	sv.field.fast_natural = false
	var ok_load: bool = sv.load_pages_from_generator(sr.pages, abs_folder, surface_key)
	check(ok_load and sv.active_cuts == int(sr.stamps), "CaveVolume loaded all standard .v1 pages")
	sv.finish_all_jobs()

	# Unmodified simulation EarthExcavation opens the very same .v1 files.
	var native = Dig.new()
	check(native.open(abs_folder, surface_key), "native EarthExcavation.open on generated page folder")
	var focus_pts := []
	for c: Vector3i in sr.pages:
		focus_pts.append((Vector3(c) + Vector3.ONE * 0.5) * 16.0)
	check(native.focus(focus_pts) != "error", "native EarthExcavation.focus loaded pages")
	check(native.active_cuts == int(sr.stamps) and native.tiles.size() > 0, "native EarthExcavation meshed generated cave pages")

	# Replication to fresh native EarthExcavation via join_frames/receive.
	var native_client = Dig.new()
	for pkt in native.join_frames():
		native_client.receive(pkt)
	check(native_client.checksum == native.checksum and native_client.active_cuts == native.active_cuts, "native join_frames/receive converges on generated cave")

	# Reopen from disk persistence.
	var reboot = Dig.new()
	check(reboot.open(abs_folder, surface_key) and reboot.focus(focus_pts) != "error", "reopen .v1 persistence")
	check(reboot.checksum == native.checksum, "reopened .v1 checksum matches")

	# Dig through native EarthExcavation.dig inside cave floor.
	native._last_ms.clear()
	var tp: Vector3 = sr.main_path[sr.main_path.size() / 2]
	var fh: Vector3 = native.trace(tp + Vector3(0, 3, 0), Vector3.DOWN, 10.0)
	var feet: Vector3 = fh if fh.is_finite() else tp
	var inv: Vector3 = native.map.inverse(feet)
	var before_cuts: int = native.active_cuts
	var pkt: Dictionary = native.dig("tester", {"position": {"x": inv.x, "y": inv.y, "z": inv.z}, "orientation_yaw": 0.0, "transport_session_id": "t1"}, -1.3, 1)
	check(pkt.get("mode", "") == "cut" and native.active_cuts == before_cuts + 1, "native dig() works on generated cave voxels")

	# Clean up temporary page folders under user:// only.
	_remove_tree(abs_folder)

	print("CAVE_GENERATOR_TEST ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)


func _remove_tree(path: String) -> void:
	var d := DirAccess.open(path)
	if d != null:
		for f in d.get_files():
			d.remove(f)
		DirAccess.remove_absolute(path)
	# Parent with surface profile suffixes.
	var parent := path.get_base_dir()
	var base_name := path.get_file()
	var pd := DirAccess.open(parent)
	if pd != null:
		for sub in pd.get_directories():
			if sub.begins_with(base_name):
				_remove_tree(parent.path_join(sub))
