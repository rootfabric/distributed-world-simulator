extends SceneTree

const Flight := preload("res://scenes/research/earth_flight/earth.tscn")
var failed := false

func _initialize() -> void:
	call_deferred("_test")

func check(ok: bool, reason: String) -> void:
	if not ok:
		push_error(reason)
		failed = true

func _test() -> void:
	var sim = Flight.instantiate()
	root.add_child(sim)
	sim.set_process(false)
	var earth = sim.earth
	var mesh = earth.terrain.mesh
	var lattice_meshes := []
	for mi in earth.lattice_levels:
		lattice_meshes.append(mi.mesh)
	check(mesh.surface_get_array_len(0)==earth.RINGS*earth.SECTORS+1,"fixed rings")
	check(earth.lattice_levels.size()==earth.LATTICE_LEVELS,"lattice levels")
	for site in range(sim.SITES.size()):
		sim._home(site)
		sim._update_camera()
		check(earth.materials[0].get_shader_parameter("lattice_on")==true,"lattice follows the camera")
		check(is_finite(sim.grade) and sim.grade >= 0. and sim.grade < 9000.,"site elevation")
		print("SITE ",site+1,"  ",sim.grade)
		if site == 2:
			check(earth.cover.tree_factor<.01,"no conifers in Sahara")
		if site == 0:
			check(earth.cover.tree_factor>.95,"Alpine forest")
			var tested := false
			for tree in earth.cover.trees:
				if tree.z>.52:
					var step := Vector2(-.18,0.)
					var axis: int = earth.cover.weights.max_axis_index()
					var origin: Vector2 = Vector2(tree.x,tree.y) + earth.cover.projections[axis].affine_inverse() * Vector2(.37,0.)
					var saved: Vector2 = earth.cover.centers[axis]
					earth.cover.centers[axis] = origin
					var shifted: Vector2 = earth.cover.slide(step,sim.grade)
					earth.cover.centers[axis] = saved
					check(shifted.x>step.x,"trunk blocks walker")
					tested = true
					break
			check(tested,"tree instance")
	for pole in [Vector3.UP,Vector3.DOWN,Vector3.LEFT]:
		var height: float = earth.get_surface_height(pole)
		for delta in [-1.e-8,1.e-8]:
			var next: float = earth.get_surface_height((pole+Vector3.BACK*delta).normalized())
			check(absf(next-height)<.1,"continuity at pole and antimeridian")
	check(earth.get_surface_height(earth.direction(0.,-150.))==0.,"mid-Pacific")
	check(earth.get_surface_height(earth.direction(27.99,86.92))>5000.,"Himalaya")
	sim._home()
	sim._update_camera()
	check(sim.grade>1250. and sim.grade<1310.,"Wengen")
	var start: Vector3 = sim.frame.y
	for i in range(120):
		sim._manual(1./60.,Vector3.FORWARD,false)
	check(start.angle_to(sim.frame.y)*earth.RADIUS>3.8,"walk")
	sim.vertical = 4.4
	for i in range(26):
		sim._manual(1./60.,Vector3.ZERO,false)
	check(sim.altitude>.85 and sim.altitude<1.1,"Earth gravity")
	for i in range(50):
		sim._manual(1./60.,Vector3.ZERO,false)
	check(sim.altitude==0.,"ground clearance")
	for sideways in [false,true]:
		sim._start_bench(sideways)
		var peak := 0.
		for i in range(2100):
			sim._auto(1./60.)
			if i%20==0:
				sim._update_camera()
				check(sim.camera.near<sim.altitude+sim.EYE,"near plane")
			peak=maxf(peak,sim.altitude)
			if sim.route.is_empty():
				break
		sim._update_camera()
		check(peak==sim.ORBIT and sim.altitude==0. and not sim.flight,"orbit round trip")
		check(sim.frame.y.is_normalized() and sim.frame.determinant()>.99999,"orientation")
		check(earth.terrain.mesh==mesh,"mesh reuse")
		check(earth.lattice_levels.size()==earth.LATTICE_LEVELS,"lattice reuse")
		if sideways:
			check(sim.traverse_m>5000000.,"long traverse")
		else:
			check(start.distance_to(sim.frame.y)<.000001,"home landing")
	print("EARTH_FLIGHT_TEST ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
