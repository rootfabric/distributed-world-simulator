extends SceneTree
## Headless verification of biome/planet-part cave planning and porting data contracts.

const Sel = preload("res://scripts/world/planetary/caves/cave_biome_selector.gd")
const Catalog = preload("res://scripts/world/planetary/caves/cave_catalog.gd")
const Elev = preload("res://scripts/research/earth_flight/elevation.gd")
const VoxelMap = preload("res://scripts/world/earth/earth_voxel_map.gd")
const Pages = preload("res://scripts/world/earth/earth_voxel_pages.gd")
const Excavation = preload("res://scripts/world/earth/earth_excavation.gd")
const Climate = preload("res://scripts/world/planetary/surface_climate.gd")

var _failures := []


func _initialize() -> void:
	call_deferred("_run")


func check(cond: bool, label: String) -> void:
	if not cond:
		_failures.append(label)
		print("FAIL: ", label)


func _run() -> void:
	create_timer(240.0).timeout.connect(func():
		print("CAVE_BIOME_PORT_TEST TIMEOUT")
		OS.kill(OS.get_process_id())
	)
	var t0 := Time.get_ticks_msec()
	var map = VoxelMap.new()
	var sel = Sel.new()
	check(sel.setup(20260726, "earth"), "selector setup")
	sel.warm_dem(map)

	# 1. Real DEM + biome sanity on landmarks (lat/lon exact direction, not tangent).
	var ant: Dictionary = sel.inspect_direction(Elev.direction(-80.0, 0.0), map)
	check(float(ant.temp_c) < 0.0 and int(ant.biome_code) == Sel.BIOME_TUNDRA, "Antarctica cold tundra code d=" + str(ant.temp_c) + " b=" + str(ant.biome))
	check(float(ant.snow_mask) > 0.3, "Antarctica snow mask positive")

	var pac: Dictionary = sel.inspect_direction(Elev.direction(-20.0, -150.0), map)
	check(float(pac.elevation_m) <= 0.01 and int(pac.biome_code) == Sel.BIOME_OCEAN, "Pacific is ocean biome")
	check(float(pac.p_cave) == 0.0, "open ocean has zero cave probability")

	var sah: Dictionary = sel.inspect_direction(Elev.direction(23.0, 10.0), map)
	check(float(sah.elevation_m) > 200.0, "Sahara land elevation from real DEM")

	var amz: Dictionary = sel.inspect_direction(Elev.direction(-3.0, -60.0), map)
	check(float(amz.temp_c) > 16.0, "Amazon warm equatorial mean temperature")

	# Spawn pad coordinate exactness:
	var u_local: Vector3 = sel.unit_body_direction(0.0, 0.0, map)
	check(absf(rad_to_deg(asin(u_local.y)) - VoxelMap.LAT * 180.0 / PI) < 0.01, "spawn local origin maps to spawn latitude")
	var st_lat: Dictionary = sel.pipeline.sample_dem(u_local, 969.0)
	check(absf(float(st_lat.latitude_rad) - asin(u_local.y)) < 1e-6, "sample_dem latitude_rad matches body direction")
	# Exact tangent inverse for distant Northern Hemisphere target (Sahara-like 23N 15E):
	var xz_sah := sel.local_xz_for_lat_lon(23.0, 15.0, map)
	var u_back: Vector3 = sel.unit_body_direction(xz_sah.x, xz_sah.y, map)
	check(absf(rad_to_deg(asin(u_back.y)) - 23.0) < 0.01 and absf(rad_to_deg(atan2(-u_back.z, u_back.x)) - 15.0) < 0.02, "tangent inverse preserves exact distant lat/lon")

	# Protected pad & hill patch have zero cave probability.
	for off: Vector2 in [Vector2(0, -60), Vector2(80, -60), Vector2(-120, -20), Vector2(-30, -20)]:
		var inf_p: Dictionary = sel.inspect_point(off.x, off.y, map)
		check(float(inf_p.p_cave) == 0.0, "protected pad/hill area has zero cave p at " + str(off))

	# 2. Biome code & cave plan independence from diurnal weather.
	var u_w: Vector3 = Elev.direction(25.0, -10.0)
	var st_w: Dictionary = sel.pipeline.sample_dem(u_w, 900.0)
	var st_day: Dictionary = st_w.duplicate(true)
	var st_night: Dictionary = st_w.duplicate(true)
	Climate.weather(st_day, Vector3(0, 1, 0), 0.0)
	Climate.weather(st_night, Vector3(0, -1, 0), 43200.0)
	check(int(st_day.biome_code) == int(st_night.biome_code) and int(st_day.biome_code) == int(st_w.biome_code), "biome_code unchanged by Climate.weather day/night")

	# 3. Statistical dependency across biomes/lithologies and parts of the planet.
	# Sample real Earth land points across broad region pools; find macro-cells via local (x,z) for cells that stay
	# in local tangent vicinity OR plan using exact global angular regions -> use local macro-cell planner in regional boxes
	# chosen around real geographic centers via VoxelMap.geographic.
	var regions := [
		{"key": "karst_temperate_europe", "lat": 46.0, "lon": 12.0, "radius_km": 90.0, "prefer_lith": "limestone"},
		{"key": "sahara_desert", "lat": 23.5, "lon": 9.0, "radius_km": 220.0, "prefer_lith": ""},
		{"key": "amazon_forest", "lat": -4.0, "lon": -62.0, "radius_km": 220.0, "prefer_lith": ""},
		{"key": "siberia_tundra", "lat": 67.0, "lon": 100.0, "radius_km": 220.0, "prefer_lith": ""},
		{"key": "antarctica_ice", "lat": -80.0, "lon": 0.0, "radius_km": 90.0, "prefer_lith": ""},
	]
	# Note: local tangent coordinates near poles distort lat/lon; for global statistics use exact-direction micro-plan
	# with same rule weights/probability & RNG hash (mirrors plan_cell roll & weights without tangent distortion):
	var stats := {}
	var total_cells := 0
	var total_spawned := 0
	var rng_s := RandomNumberGenerator.new()
	rng_s.seed = 777

	for reg: Dictionary in regions:
		var cells_sampled := 0
		var spawned := 0
		var by_type := {}
		var by_lith_spawn := {}
		var by_lith_total := {}
		var p_sum := 0.0
		var coast_cells := 0
		var sea_cave_on_coast := 0
		var lava_on_basalt := 0
		var aeol_on_sandstone := 0
		var karst_on_lime := 0
		var moulins_on_snow := 0
		# Use exact-direction angular micro-cells around target region center for planet-faithful sampling:
		var center_u := Elev.direction(float(reg.lat), float(reg.lon))
		var rad_rad := float(reg.radius_km) / 6371.0
		while cells_sampled < 700:
			# Uniform in disc in tangent plane around center_u.
			var a := rng_s.randf() * TAU
			var r := rad_rad * sqrt(rng_s.randf())
			var east := Vector3.UP.cross(center_u)
			if east.length_squared() < 1e-6:
				east = Vector3.RIGHT
			east = east.normalized()
			var north := center_u.cross(east).normalized()
			var tan_off := (east * cos(a) + north * sin(a)) * sin(r)
			var u: Vector3 = (center_u * cos(r) + tan_off).normalized()
			var h: float = map._dem.get_surface_height(u)
			var info: Dictionary = sel.inspect_direction(u, map)
			cells_sampled += 1
			var code := int(info.biome_code)
			var bname := String(info.biome)
			var lith := String(info.lithology)
			var key_b := bname + "/" + lith
			if not by_lith_total.has(key_b):
				by_lith_total[key_b] = [0, 0]
			by_lith_total[key_b][0] += 1
			p_sum += float(info.p_cave)
			if str(info.landform) == "coast":
				coast_cells += 1
			# Cell roll hashed by exact (u cell index at ~1.5 km scale) -> deterministic.
			var gx := int(floor(atan2(-u.z, u.x) * 6371.0 / 1.6))
			var gy := int(floor(asin(clampf(u.y, -1.0, 1.0)) * 6371.0 / 1.6))
			var cell_rng := RandomNumberGenerator.new()
			cell_rng.seed = Sel.seed_from_parts(["cave-biome-r1", "earth", sel.world_seed, gx, gy, Sel.CAVE_GEN_VERSION])
			var roll := cell_rng.randf()
			if roll >= float(info.p_cave) or float(info.weight_sum) <= 0.0:
				continue
			spawned += 1
			total_spawned += 1
			var tw := cell_rng.randf() * float(info.weight_sum)
			var pick_type := "karst_dendritic"
			for tid: String in Catalog.IDS:
				var wv := float((info.weights as Dictionary).get(tid, 0.0))
				if wv <= 0.0:
					continue
				if tw < wv:
					pick_type = tid
					break
				tw -= wv
			by_type[pick_type] = int(by_type.get(pick_type, 0)) + 1
			by_lith_total[key_b][1] += 1
			if pick_type == "lava_tube" and lith == "basalt":
				lava_on_basalt += 1
			if pick_type == "aeolian_alcove" and lith == "sandstone":
				aeol_on_sandstone += 1
			if pick_type in ["karst_dendritic", "karst_labyrinth", "karst_shaft"] and lith == "limestone":
				karst_on_lime += 1
			if pick_type == "glacier_moulin" and float(info.snow_mask) > 0.35:
				moulins_on_snow += 1
			if pick_type == "sea_cave" and str(info.landform) == "coast":
				sea_cave_on_coast += 1
			by_lith_spawn[lith] = int(by_lith_spawn.get(lith, 0)) + 1
		var freq := float(spawned) / float(cells_sampled)
		stats[reg.key] = {
			"cells": cells_sampled, "spawned": spawned, "frequency": snappedf(freq, 0.001),
			"mean_cell_p": snappedf(p_sum / float(cells_sampled), 0.001),
			"by_type": by_type, "by_lithology_spawn": by_lith_spawn,
			"lith_groups": _format_lith_groups(by_lith_total),
			"sea_cave_coast_ratio": snappedf(float(sea_cave_on_coast) / float(maxi(1, _type_count(by_type, "sea_cave"))), 0.01),
			"lava_basalt_ratio": snappedf(float(lava_on_basalt) / float(maxi(1, _type_count(by_type, "lava_tube"))), 0.01),
			"aeol_sandstone_ratio": snappedf(float(aeol_on_sandstone) / float(maxi(1, _type_count(by_type, "aeolian_alcove"))), 0.01),
			"karst_lime_ratio": snappedf(float(karst_on_lime) / float(maxi(1, _type_count(by_type, "karst_dendritic") + _type_count(by_type, "karst_labyrinth") + _type_count(by_type, "karst_shaft"))), 0.01),
			"moulin_snow_ratio": snappedf(float(moulins_on_snow) / float(maxi(1, _type_count(by_type, "glacier_moulin"))), 0.01),
		}

	# Region-level differentiation assertions:
	check(float(stats.karst_temperate_europe.frequency) > 0.12, "temperate Europe karst-prone region has non-trivial cave frequency: " + str(stats.karst_temperate_europe.frequency))
	check(float(stats.karst_temperate_europe.frequency) != float(stats.sahara_desert.frequency), "different parts of planet have different cave frequencies")
	# Lithology-conditioned frequency: limestone provinces clearly exceed granite bedrock.
	var lime_num := 0
	var lime_den := 0
	var gran_num := 0
	var gran_den := 0
	for reg_key: String in stats:
		var g: Dictionary = stats[reg_key].lith_groups
		if g.has("limestone"):
			lime_num += int(g.limestone[1])
			lime_den += int(g.limestone[0])
		if g.has("granite"):
			gran_num += int(g.granite[1])
			gran_den += int(g.granite[0])
	var lime_freq := float(lime_num) / float(maxi(1, lime_den))
	var gran_freq := float(gran_num) / float(maxi(1, gran_den))
	check(lime_freq > gran_freq * 2.2, "limestone provinces yield >> granite caves: " + str(lime_freq) + " vs " + str(gran_freq))

	# Geology-consistent type origins across all regions:
	for rk: String in stats:
		var rs: Dictionary = stats[rk]
		check(float(rs.lava_basalt_ratio) >= 0.95, rk + " lava tubes originate on basalt")
		check(float(rs.karst_lime_ratio) >= 0.98, rk + " karst originates on limestone (ratio=" + str(rs.karst_lime_ratio) + ")")
		if _type_count(rs.by_type, "aeolian_alcove") >= 3:
			check(float(rs.aeol_sandstone_ratio) >= 0.80, rk + " aeolian alcoves mainly on sandstone (some on arid limestone cliffs allowed)")
	# Antarctic ice region dominated by glacier moulins; Sahara dominated by aeolian/suffosion rather than glacier moulins.
	check(int(stats.antarctica_ice.by_type.get("glacier_moulin", 0)) > _total_type(stats.antarctica_ice.by_type) * 0.5, "Antarctica ice moulins majority")
	check(int(stats.sahara_desert.by_type.get("glacier_moulin", 0)) == 0, "Sahara has no glacier moulins")
	check(int(stats.sahara_desert.by_type.get("aeolian_alcove", 0)) >= int(stats.sahara_desert.by_type.get("lava_tube", 0)), "Sahara aeolian alcoves >= lava tubes")
	check(absf(float(stats.sahara_desert.frequency) - float(stats.karst_temperate_europe.frequency)) > 0.04, "Sahara and temperate karst region frequencies differ materially")

	# 4. Local plan_cell order-independence, determinism, protected bounds and wire round-trip.
	var base_c := Vector2i(3, -5)
	var cells := []
	for dx in range(-6, 7):
		for dz in range(-6, 7):
			cells.append(base_c + Vector2i(dx, dz))
	var forward_map := {}
	var rev_map := {}
	# Materialize unique descriptors once per descriptor for exact byte checks below.
	var unique_desc := {}
	for c: Vector2i in cells:
		var ds: Array = sel.plan_cell(c, map)
		for d: Dictionary in ds:
			unique_desc[Sel.descriptor_id(d)] = d
	for c: Vector2i in cells:
		var a1: Array = []
		for d: Dictionary in sel.plan_cell(c, map):
			a1.append(Sel.descriptor_to_wire(d))
		forward_map[c] = a1
	var reversed_cells := cells.duplicate()
	reversed_cells.reverse()
	var sel2 = Sel.new()
	sel2.setup(20260726, "earth")
	for c2: Vector2i in reversed_cells:
		var a2: Array = []
		for d: Dictionary in sel2.plan_cell(c2, map):
			a2.append(Sel.descriptor_to_wire(d))
		rev_map[c2] = a2
	var order_ok := true
	for c: Vector2i in cells:
		if JSON.stringify(forward_map[c]) != JSON.stringify(rev_map[c]):
			order_ok = false
	check(order_ok and unique_desc.size() > 0, "plan_cell order-independent and deterministic across instances, caves present in 13x13 local patch n=" + str(unique_desc.size()))

	# Check wire round-trip for all descriptors; materialize first 8 for exact page/byte checks.
	var wire_exact := true
	var pages_exact := true
	var first_check_done := 0
	for id_k: String in unique_desc:
		var d: Dictionary = unique_desc[id_k]
		var wire_arr: Array = Sel.descriptor_to_wire(d)
		var json_str := JSON.stringify(wire_arr)
		var decoded_arr: Array = JSON.parse_string(json_str)
		var d2: Dictionary = Sel.descriptor_from_wire(decoded_arr)
		if Sel.descriptor_to_wire(d2) != wire_arr:
			wire_exact = false
		if first_check_done < 4:
			var r1: Dictionary = sel.materialize_from_descriptor(d, map)
			var r2: Dictionary = sel2.materialize_from_descriptor(d2, map)
			if r1.pages.size() != r2.pages.size():
				pages_exact = false
			else:
				for chunk: Vector3i in r1.pages:
					if not r2.pages.has(chunk) or Pages.encode(chunk, r1.pages[chunk]) != Pages.encode(chunk, r2.pages[chunk]):
						pages_exact = false
						break
			first_check_done += 1
	check(wire_exact, "wire integer descriptor round-trip exact")
	check(pages_exact, "JSON->descriptor->CaveGenerator pages byte-identical across two selectors")

	# Local bounds protection: plan 9x9 cells tightly around spawn and materialize at most 6 of them.
	var near_pad_cells := []
	for dx in range(-3, 4):
		for dz in range(-3, 4):
			near_pad_cells.append(Vector2i(floori((dx * 320.0) / 320.0), floori((-60.0 + dz * 320.0) / 320.0)))
	var checked_bounds := 0
	var all_outside_pad := true
	for pc: Vector2i in near_pad_cells:
		for pd: Dictionary in sel.plan_cell(pc, map):
			if checked_bounds < 3:
				var pr: Dictionary = sel.materialize_from_descriptor(pd, map)
				var pbb: AABB = pr.bounds
				var pmin := Vector2(pbb.position.x, pbb.position.z)
				var pmax := Vector2(pbb.end.x, pbb.end.z)
				var closest := Vector2(clampf(0.0, pmin.x, pmax.x), clampf(-60.0, pmin.y, pmax.y))
				if closest.length() < 150.0:
					all_outside_pad = false
				checked_bounds += 1
	check(all_outside_pad, "cave AABBs do not overlap protected 150m pad circle")

	# 5. Stock EarthExcavation still consumes materialized pages and replicates with equal checksum.
	var ex_a = Excavation.new()
	ex_a.map.relief = ex_a.Relief.new("base 0")
	ex_a.field.map.relief = ex_a.map.relief
	# Choose smallest cave among unique descriptors so stock SurfaceNet focus check stays quick.
	var best_len := INF
	var one_d: Dictionary = unique_desc.values()[0]
	for dk: String in unique_desc:
		var dd: Dictionary = unique_desc[dk]
		var lm := float(dd.length) * (0.5 if String(dd.type) == "karst_shaft" else 1.0) * float(dd.size)
		if lm < best_len:
			best_len = lm
			one_d = dd
	var cave_one: Dictionary = sel.materialize_from_descriptor(one_d, map)
	var tmp_dir := ProjectSettings.globalize_path("user://cave_biome_port_test/%d" % OS.get_process_id())
	check(ex_a.open(tmp_dir, "base 0"), "stock EarthExcavation opens cave dir")
	var folder_a: String = ex_a._path("base 0", ex_a._folder)
	DirAccess.make_dir_recursive_absolute(folder_a)
	for chunk: Vector3i in cave_one.pages:
		var pts: Array = cave_one.pages[chunk]
		for st in range(0, pts.size(), 4096):
			var f := FileAccess.open(folder_a.path_join("%d_%d_%d.v1" % [chunk.x, chunk.y, chunk.z]), FileAccess.WRITE if st == 0 else FileAccess.READ_WRITE)
			if st > 0:
				f.seek_end()
			f.store_buffer(Pages.encode(chunk, pts.slice(st, st + 4096)))
			f.close()
	ex_a.open(tmp_dir, "base 0")
	var focus_list := []
	for chunk: Vector3i in cave_one.pages:
		focus_list.append((Vector3(chunk) + Vector3.ONE * 0.5) * 16.0)
	ex_a.focus(focus_list)
	var ex_b = Excavation.new()
	ex_b.map.relief = ex_a.map.relief
	ex_b.field.map.relief = ex_a.map.relief
	for pkt in ex_a.join_frames():
		ex_b.receive(pkt)
	check(ex_a.checksum == ex_b.checksum and ex_a.checksum != "", "stock EarthExcavation checksum matches on replicated biome-planned cave")

	# Average JSON bytes of descriptor in begin.caves vs raw .v1 bytes for same cave:
	var one_wire_json_len := JSON.stringify(Sel.descriptor_to_wire(one_d)).length()
	var summary := {
		"elapsed_ms": Time.get_ticks_msec() - t0,
		"landmark_samples": {
			"antarctica": {"temp_c": snappedf(float(ant.temp_c), 1.0), "biome": ant.biome, "snow": snappedf(float(ant.snow_mask), 0.01)},
			"pacific": {"biome": pac.biome, "p_cave": pac.p_cave},
			"sahara": {"elevation_m": snappedf(float(sah.elevation_m), 1.0), "biome": sah.biome, "lithology": sah.lithology, "p_cave": sah.p_cave},
			"amazon": {"temp_c": snappedf(float(amz.temp_c), 1.0), "biome": amz.biome, "lithology": amz.lithology, "p_cave": amz.p_cave},
		},
		"lithology_frequency": {"limestone_p": snappedf(lime_freq, 0.001), "granite_p": snappedf(gran_freq, 0.001)},
		"region_stats": stats,
		"local_patch_13x13_cave_count": unique_desc.size(),
		"wire_vs_pages_size": {
			"descriptor_json_bytes": one_wire_json_len,
			"cave_v1_bytes": int(cave_one.pages_bytes),
			"descriptor_to_v1_ratio": snappedf(float(one_wire_json_len) / maxf(1.0, float(cave_one.pages_bytes)), 0.0001),
		},
		"stock_excavation_checksum_equal": ex_a.checksum == ex_b.checksum,
		"failures": _failures.size(),
	}
	var out_user := ProjectSettings.globalize_path("user://cave_biome_port")
	DirAccess.make_dir_recursive_absolute(out_user)
	var jf := FileAccess.open(out_user.path_join("biome_port_test_summary.json"), FileAccess.WRITE)
	jf.store_string(JSON.stringify(summary, "  "))
	jf.close()
	var opt_env := OS.get_environment("DWS_CAVE_BIOME_ARTIFACTS")
	if not opt_env.is_empty():
		DirAccess.make_dir_recursive_absolute(opt_env)
		var jf2 := FileAccess.open(opt_env.path_join("biome_port_test_summary.json"), FileAccess.WRITE)
		if jf2 != null:
			jf2.store_string(JSON.stringify(summary, "  "))
			jf2.close()

	print("CAVE_BIOME_PORT_JSON " + JSON.stringify(summary))
	if _failures.is_empty():
		print("CAVE_BIOME_PORT_TEST PASS")
		quit(0)
	else:
		print("CAVE_BIOME_PORT_TEST FAIL count=", _failures.size())
		quit(1)


static func _type_count(d: Dictionary, key: String) -> int:
	return int(d.get(key, 0))


static func _total_type(d: Dictionary) -> int:
	var s := 0
	for k in d:
		s += int(d[k])
	return s


static func _format_lith_groups(raw: Dictionary) -> Dictionary:
	var out := {}
	# Aggregate by lithology suffix.
	var agg := {}
	for k: String in raw:
		var parts := k.split("/")
		var lith := parts[parts.size() - 1]
		if not agg.has(lith):
			agg[lith] = [0, 0]
		agg[lith][0] += int(raw[k][0])
		agg[lith][1] += int(raw[k][1])
	for lith: String in agg:
		out[lith] = agg[lith]
	return out
