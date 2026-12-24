extends "res://tests/research/surface_cave/support.gd"


func cantilever() -> void:
	var flex = F.Support.Flex
	# Clamp station zero. Compare the free-end response against PL³/3EI.
	var k: Array = flex.element(2000.0, 2.0)
	var solution: Dictionary = flex.Graph.solve_dense([k[2].slice(2), k[3].slice(2)], [300.0, 0.0])
	check(solution.success and is_equal_approx(solution.details.x[0], 0.4)
		and is_equal_approx(solution.details.x[1], 0.3), "cantilever displacement and slope")


func _run() -> void:
	cantilever()
	lab.gallery = true
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	var terrain := lab.terrain
	var field := terrain.field
	original = field.snapshot(true)
	var pillar := {"position": Vector3(0, 1.2, 0.375), "normal": Vector3.BACK}
	for g in Lab.GRAVITIES:
		var sample: F = original.snapshot(true)
		sample.gravity = g
		var cut := sample.edit(pillar.position, pillar.normal, G.START, false)
		check((g > 1) == (sample.blocks.size() > 1), "gravity selects collapse")
		check((g > 0) == (cut.support.moment > 0), "gravity bending moment")
		print("g=", g, " moment=", cut.support.moment, " ratio=", cut.support.risk, " blocks=", sample.blocks.size())
		check_balance(sample)
		if g == 0:
			sample.gravity = 9.80665
			var reloaded := sample.reload_spans(G.START)
			check(reloaded.support.mass_kg > 10000 and sample.blocks.size() > 1, "reload airborne span")
			check_balance(sample)
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_3
	lab._unhandled_input(key)
	var previous := 0.0
	var initial_flex := 0.0
	for i in range(3):
		var impact := lab.use_tool(false, false, false, true)
		if not impact.has("impact"):
			printerr("FAILED strike ", impact, lab.aim())
			quit(1)
			return
		var damage: float = impact.support.peak_damage
		print("impact=", i, " damage=", damage, " deflection=", impact.support.deflection)
		check(damage > previous and damage < 1 and field.blocks.is_empty(), "cyclic growth")
		previous = damage
		if i == 0:
			initial_flex = impact.support.deflection
		else:
			check(impact.support.deflection > initial_flex, "cracked section softens")
		await physics_frame
		await physics_frame
	audit("bent")
	check(field.save(slot), "cracks saved")
	var resumed: F = original.snapshot(true)
	check(resumed.restore(slot) and resumed.cracks == field.cracks and resumed.flex == field.flex, "restore cracks")
	resumed.gravity = 0.0
	var target := lab.aim()
	for i in 2:
		resumed.strike(target.position, target.normal, G.START)
	check(resumed.blocks.size() > 1, "zero-g pulse breaks aged roof")
	check_balance(resumed)
	# Exercise the actual rigid backend at all four accelerations on one
	# isolated piece, then restore the full contact set.
	var probe := Lab.Terrain.Rock.new()
	var piece: Dictionary = resumed.blocks.values()[0].duplicate(true)
	piece.pose = Transform3D(Basis.IDENTITY, Vector3(0, 70, 0))
	piece.v = Vector3.RIGHT
	piece.spin = Vector3.UP
	probe.setup("free", piece, 0.0, terrain.stone)
	terrain.add_child(probe)
	await physics_frame
	await physics_frame
	for g in [0.0, 0.001, 1.62, 9.80665]:
		probe.set_gravity(g)
		await physics_frame
		await physics_frame
		var v := probe.linear_velocity
		for tick in 30:
			await physics_frame
		var a := (v.y - probe.linear_velocity.y)*Engine.physics_ticks_per_second/30
		print("free acceleration=", a, " lateral=", probe.linear_velocity.x)
		check(absf(a-g) < 0.00001 and is_equal_approx(probe.linear_velocity.x, 1.0), "local acceleration / inertia")
	probe.free()
	# Undercut the previously stressed roof, without loading a player slot.
	lab.respawn()
	var cut := terrain.start_tool(pillar, G.START, false, false)
	check(cut.has("changed") and terrain.bodies.size() > 1, "rigid assembly creation")
	check_balance(field)
	var mass := 0.0
	var initial := {}
	for b in terrain.bodies.values():
		mass += b.mass
		initial[b.key] = b.transform
	check(is_equal_approx(mass, cut.support.mass_kg), "detached mass")
	for tick in 150:
		await physics_frame
	var hits := 0
	var pairs := 0
	var rotated := 0
	var fallen := 0
	for b in terrain.bodies.values():
		hits += b.contacts
		pairs += b.rock_contacts
		if b.basis.get_rotation_quaternion().get_angle() > 0.02:
			rotated += 1
		if b.position.y < initial[b.key].origin.y - 0.5:
			fallen += 1
		check(b.position.y > -0.1, "no floor tunnelling")
	print("mass=", mass, " count=", terrain.bodies.size(), " rotated=", rotated, " fallen=", fallen, " hits=", hits, " pair hits=", pairs)
	check(hits > pairs and pairs > 0 and rotated > 1 and fallen > 1, "rotation, terrain and mutual contacts")
	terrain._capture(field)
	check(field.save(slot) and resumed.restore(slot) and resumed.blocks == field.blocks, "persist pose and momentum")
	terrain.follow(Vector3(64, 0, 0))
	check(terrain.bodies.is_empty(), "unload bodies")
	terrain.follow(Vector3.ZERO)
	check(terrain.bodies.size() == resumed.blocks.size(), "rebind bodies once")
	var chosen = terrain.bodies.values()[0]
	var eye := G.START + Vector3.UP * 1.55
	print("first range=", eye.distance_to(chosen.position))
	for b in terrain.bodies.values():
		if eye.distance_to(b.position) < eye.distance_to(chosen.position):
			chosen = b
	print("nearest range=", eye.distance_to(chosen.position))
	var count: int = terrain.field.blocks[chosen.key].units
	var stock := terrain.field.stock
	var recovered := terrain.start_tool({"collider": chosen, "position": chosen.position, "normal": Vector3.UP}, G.START, false, false)
	if not recovered.has("changed"):
		print(recovered)
	check(recovered.has("changed") and terrain.field.stock == stock + count, "mine block once")
	check_balance(terrain.field)
	var bad := F.Store.read(slot, field.noise.seed)
	bad.blocks.values()[0].mass = -1.0
	check(not F.Store.valid_dynamics(bad), "reject invalid mass")
	DirAccess.remove_absolute(slot)
	if not failed:
		print("CAVE_FRAGMENTS_PASS")
	quit(1 if failed else 0)
