extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/building_range.gd")
var scene: Scene

func _initialize():
	call_deferred("run")

func run():
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	scene.top = false
	scene._guide()
	for tick in 2100:
		await physics_frame
		if not scene._busy():
			break
	await physics_frame
	var b := scene.models[1]
	var best := 0.0
	var pixel := Vector2.ZERO
	for g in b.debris.parked:
		for box in g.parts:
			var p := scene.camera.unproject_position(g.body.to_global(box.get_center()))
			if p.y>720 or g.kg<=best:
				continue
			var ray := scene.camera.project_ray_origin(p)
			var q := PhysicsRayQueryParameters3D.create(ray,ray+scene.camera.project_ray_normal(p)*120,14)
			var found := b.get_world_3d().direct_space_state.intersect_ray(q)
			if found.get("collider")==g.body:
				best = g.kg
				pixel = p
	print("lost=",b.deck_losses," parked=",b.debris.parked.size()," target_kg=",best," pixel=",pixel)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = pixel
	click.pressed = true
	var start := scene.launched
	scene._input(click)
	for tick in 14:
		await physics_frame
	print("launched_delta=",scene.launched-start," splits=",b.debris.splits," active=",b.debris.active.size()," mass_error=",b.balance())
	scene.free()
	quit()
