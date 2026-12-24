extends "res://tests/research/surface_cave/seams.gd"
const Geology = preload("res://scripts/research/surface_cave/geology.gd")
const Geo = Geology.Geo
var checks := 0


func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		failed = true
		printerr("FAILED ", reason)


func _sample(site: int, kind: int, settings: Array, base := PackedFloat32Array()) -> Geo:
	var sample := Geo.new()
	sample.configure(site, kind, settings)
	sample.base = base
	check(sample.generate(20260726), "field generation")
	return sample


func _modes(first: Geo) -> void:
	var previous := []
	for kind in Geo.NAMES.size():
		var f := _sample(2, kind, Geo.DEFAULTS, first.base)
		check(f.zone == 2 and f.base == first.base, "unchanged mountain site")
		if kind == 0:
			check(f.values == first.values and f.blocks == first.blocks, "seed reproduction")
		for prior in previous:
			check(f.values != prior, "different solid geometry")
		previous.append(f.values)
		var before := f.blocks.size()
		var result := f.rockfall(Geo.SPAWN)
		check(result.has("rockfall"), "overloaded ledge %d" % kind)
		if not result.has("rockfall"):
			continue
		var support: Dictionary = result.support
		var mass := 0.0
		var units := 0
		for key in f.blocks:
			if key.begins_with("1/"):
				mass += f.blocks[key].mass
				units += f.blocks[key].units
		for q in support.failed:
			check(f.original(q) < 0 and f.fine_value(q) > 0, "detached cells are empty")
		check(units == support.failed.size() and is_equal_approx(mass, support.mass_kg), "conserved rock")
		check(f.blocks.size() == before + support.pieces and support.compiled > 0, "solver and fragments")
		print("mode=", kind + 1, " loose=", before, " released=", support.pieces,
			" units=", units, " kg=", mass, " risk=", support.risk)
	for site in [0, 1]:
		var f := _sample(site, 0, Geo.DEFAULTS)
		var copy: Geo = f.snapshot(true)
		check(f.zone == site and copy.location == f.location and copy.base == f.base, "site and worker")
		check(copy.earth_height(10, -4) == f.earth_height(10, -4), "worker tangent frame")
		print("site=", site, " relief=", f.relief_m, " exposure=", f.exposure, " scree=", f.blocks.size())
		if site == 0:
			check(f.blocks.is_empty() and f.rockfall(Geo.SPAWN).has("error"), "no cliff on plain")
			var deviation := 0.0
			for i in f.tops.size():
				deviation = maxf(deviation, absf(f.tops[i] - f.base[i]))
			check(deviation < 0.25, "plain follows Earth")
		else:
			check(f.exposure > 0.12 and f.exposure < first.exposure, "transitional exposure")
	for i in Geo.DEFAULTS.size():
		var params := Geo.DEFAULTS.duplicate()
		params[i] = Geo.RANGES[i][0]
		var other := _sample(2, 0, params, first.base)
		check(other.values != first.values or other.cover != first.cover or other.blocks != first.blocks, "parameter %d" % i)
	var unloaded: Geo = first.snapshot(true)
	unloaded.gravity = 0
	check(unloaded.rockfall(Geo.SPAWN).has("error") and unloaded.changes.is_empty(), "unloaded ledges")


func _run() -> void:
	lab.terrain.free()
	lab.player.free()
	lab.lamp.free()
	lab.free()
	var scene := Geology.new()
	lab = scene
	scene.save_folder = "res://artifacts/cave/geo-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(scene.save_folder))
	root.add_child(scene)
	await physics_frame
	var first: Geo = scene.terrain.field
	check(scene.active and scene.panel.sliders.size() == 9 and scene.panel.modes.size() == 6, "controls")
	_modes(first)
	audit("initial")
	scene.toggle_base()
	check(scene.baseline.visible and not scene.terrain.visible and first.changes.is_empty(), "source comparison")
	scene.toggle_base()
	scene.trigger_fall()
	while scene.terrain.tool:
		await physics_frame
	check(scene.last_edit.has("rockfall"), "published fall")
	audit("detached")
	var poses := {}
	for key in scene.terrain.bodies:
		if key.begins_with("1/"):
			poses[key] = scene.terrain.bodies[key].position
	for i in 120:
		await physics_frame
	var fallen := 0
	for key in poses:
		var body = scene.terrain.bodies[key]
		if body.position.y < poses[key].y - 0.05:
			fallen += 1
	print("fallen=", fallen, "/", poses.size())
	check(fallen > 0, "actual rigid motion")
	var file := scene.terrain.save_path
	var count := scene.terrain.field.blocks.size()
	scene.panel.sliders[Geo.HEIGHT].value = 40
	scene.apply_settings()
	while scene.busy:
		await process_frame
	check(scene.params[Geo.HEIGHT] == 40 and scene.terrain.save_path != file, "parameter slot")
	scene.panel.reset()
	scene.change_mode(Geo.BASALT)
	while scene.busy:
		await process_frame
	check(scene.local_seed == 20260726 and scene.formation == Geo.BASALT and scene.terrain.field.revision == 0, "mode slot")
	audit("basalt")
	scene.change_mode(Geo.GRANITE)
	while scene.busy:
		await process_frame
	check(scene.terrain.save_path == file and not scene.terrain.save_error and scene.terrain.field.revision == 1
		and scene.terrain.field.blocks.size() == count, "restore collapse")
	scene._view(false)
	for i in 90:
		await physics_frame
	check(scene.player.is_on_floor() and scene.eye.current, "walk")
	print("GEOLOGY checks=", checks, " failed=", failed)
	scene.queue_free()
	await process_frame
	quit(1 if failed else 0)
