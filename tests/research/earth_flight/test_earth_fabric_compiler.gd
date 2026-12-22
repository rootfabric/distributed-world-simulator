extends SceneTree

const Compiler = preload("res://scripts/world/earth/earth_fabric_compiler.gd")
const Grips = preload("res://scripts/characters/grip_profiles.gd")
const KG := {"crate":4.0,"lamp":0.38,"shovel":1.64}
var failures := 0


func _initialize() -> void:
	_test.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _test() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var floor_body := StaticBody3D.new()
	var ground := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(20,0.4,20)
	ground.shape = shape
	ground.position.y = -0.2
	floor_body.add_child(ground)
	world.add_child(floor_body)

	var invalid := RigidBody3D.new()
	check(not Compiler.build("unknown",invalid).success and invalid.get_child_count() == 0,
		"unknown item must not produce a partial body")
	invalid.free()
	var items := {}
	for key in Grips.PROFILES:
		var body := RigidBody3D.new()
		var result := Compiler.build(key,body)
		print(key," ",result)
		check(result.success,key+" compiled")
		if not result.success:
			body.free()
			continue
		check(result.parts == body.get_child_count() and result.parts >= 3,key+" compound")
		check(result.bonds == result.parts-1 and result.min_stiffness_n_per_m > 0,key+" R2 joints")
		check(is_equal_approx(body.mass,KG[key]) and is_equal_approx(result.kg,KG[key]),key+" mass")
		check(body.physics_material_override.bounce < 0.1,key+" bounce")
		check(body.center_of_mass.is_finite() and not body.center_of_mass.is_zero_approx(),key+" COM")
		check(not Compiler.build(key,body).success and body.get_child_count() == result.parts,
			key+" reject duplicate geometry")
		var copy := RigidBody3D.new()
		check(Compiler.build(key,copy).checksum == result.checksum,key+" repeatable model")
		copy.free()
		var bounds := AABB()
		for part: CollisionShape3D in body.get_children():
			bounds = bounds.merge(part.transform * part.shape.get_debug_mesh().get_aabb())
		var dims: Vector3 = Grips.PROFILES[key].bounds
		check((bounds.size-dims).abs().length() < 0.05,key+" envelope "+str(bounds))
		body.position = Vector3(-3.0 + items.size()*3.0,1,0)
		body.gravity_scale = 0
		body.constant_force = Vector3.DOWN*9.81*body.mass
		body.continuous_cd = true
		body.linear_damp = 0.55
		body.angular_damp = 1.9
		items[key] = body
		world.add_child(body)
	for i in 360:
		await physics_frame
	for key in items:
		var body: RigidBody3D = items[key]
		print(key," y=",body.position.y," speed=",body.linear_velocity.length())
		check(body.position.is_finite() and absf(body.position.y-Grips.PROFILES[key].bounds.y*0.5) < 0.025,
			key+" floor")
		check(body.linear_velocity.length() < 0.02,key+" rests")
		var inverse := body.get_inverse_inertia_tensor()
		check(inverse.is_finite() and inverse.determinant()>0.0,key+" finite rotational response")
	# One moving body must transfer momentum to a different compiled body.
	if items.has("crate") and items.has("lamp"):
		var crate: RigidBody3D = items.crate
		var lamp: RigidBody3D = items.lamp
		crate.position = lamp.position + Vector3(0.7,0.13,0)
		crate.linear_velocity = Vector3.LEFT*4.0
		var speed := 0.0
		for i in 40:
			await physics_frame
			speed = maxf(speed,-lamp.linear_velocity.x)
		print("crate to lamp peak speed=",speed)
		check(speed > 0.2,"momentum transfer")
	world.free()
	print("EARTH_FABRIC_COMPILER ", "PASS" if failures == 0 else "FAIL")
	quit(int(failures>0))
