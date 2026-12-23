extends SceneTree

const App = preload("res://scripts/app/earth_char1_avatar_app.gd")
const Movement = App.Buildings.Movement
const Link = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_link.gd")
var app := App.new()
var motor: Movement
var soil := App.Excavation.new()
var failed := false
var comparisons := 0


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	motor = Movement.new()
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)


func actor(x := 0.0, y := 0.0, z := 0.0) -> Dictionary:
	return {"position":{"x":x,"y":y,"z":z}, "velocity":{"x":0.0,"y":0.0,"z":0.0},
		"last_input_sequence":0,"logical_player_id":"a","player_entity_id":"p","ownership_epoch":1}


# Exercise the regional boundary with the ordinary planar worker calculation.
class Worker:
	var tick := 0
	var reset_actors := {}
	var kart = null
	var teleport := preload("res://scripts/world/earth/earth_teleport.gd").new()
	var motor := Movement.new()

	func call_worker(request: Dictionary) -> Dictionary:
		var args = bytes_to_var(Marshalls.base64_to_raw(request.input))
		var floor_data = Movement.earth_floor
		var walls := Movement.earth_walls
		Movement.earth_floor = null
		Movement.earth_walls = {}
		var reply := motor.apply_fixed_tick(args[0], args[1], args[2], args[3])
		Movement.earth_walls = walls
		Movement.earth_floor = floor_data
		return {"result":Marshalls.raw_to_base64(var_to_bytes(reply))}


var remote: Link.RemoteMovement


func advance(state: Dictionary, x: float, ticks: int, z := 0.0, jump := false) -> Dictionary:
	for i in ticks:
		var intent := {"move_x":x,"move_z":z,"sprint":false,"jump_pressed":jump and i == 0}
		var seq: int = state.last_input_sequence + 1
		var result := motor.apply_fixed_tick(state, seq, intent, 1.0/60)
		var server := remote.apply_fixed_tick(state, seq, intent, 1.0/60)
		check(result.success and server.success and result.details.player == server.details.player, "prediction vs M3")
		comparisons += 1
		state = result.details.player
	return state


func check_opening() -> void:
	# Open the partition between two galleries using overlapping shovel cuts.
	# Keep the intact sill first, then remove it without widening the crown.
	var hill := App.Excavation.Hill.new()
	hill.seed()
	soil.field.hill = hill
	soil.hill = hill
	for height in [1.86, 0.55]:
		for side in [-1, 1]:
			var hit := Vector3(-19 + side * 0.64, height, -13.1)
			var feet := Vector3(-19 + side * 1.8, 0, -13.1)
			var result := hill.edit(hit, Vector3.RIGHT * side, feet, false)
			check(result.has("changed"), "cut gallery partition")
		soil.field.clear_cache()
		var state := advance(actor(-20.5, 0.005, -13.1), 0.7, 45)
		if height > 1:
			check(state.position.x < -19.6, "intact sill blocks passage")
			continue
		check(state.position.x > -17.5, "cross overlapping cuts")
		state = advance(state, -0.7, 45)
		check(state.position.x < -20.4, "return through opening")
		var edge := advance(actor(-20.5, 0.005, -12.5), 0.7, 45)
		check(edge.position.x < -19.5, "solid rim blocks the body")
		var low := advance(actor(-20.5, 0.005, -13.4), 0.7, 45)
		check(low.position.x < -19.0, "low side of opening blocks the head")


func _run() -> void:
	remote = Link.RemoteMovement.new()
	remote.link = Worker.new()
	Movement.earth_floor = soil
	var stick := {"move_x":1.0,"move_z":1.0,"sprint":false}
	for i in 5:
		stick.move_x = 1.0
		stick.move_z = 1.0
		app._shape_keyboard_intent(stick, 1.0/60)
	check(is_equal_approx(app._keyboard_velocity.length(),4.2), "diagonal walk in five ticks")
	for i in 6:
		stick = {"move_x":1.0,"move_z":1.0,"sprint":true}
		app._shape_keyboard_intent(stick, 1.0/60)
	check(is_equal_approx(app._keyboard_velocity.length(),7.0), "sprint")
	for i in 6:
		stick = {"move_x":0.0,"move_z":0.0,"sprint":false}
		app._shape_keyboard_intent(stick, 1.0/120)
		check(Vector2(stick.move_x,stick.move_z).length() <= 1.00001, "sprint release")
	check(app._keyboard_velocity.length() < 3, "braking")
	var boxes := []
	for height in [0.48,0.73,1.1,0.82,0.5,0.22]:
		boxes.append(AABB(Vector3(0.55 + boxes.size() * 0.65,0,-1),Vector3(0.7,height,2)))
	Movement.earth_walls[Vector2.ZERO] = boxes
	var state := advance(actor(), 1, 21)
	print("crest ",state.position)
	check(state.position.y == 1.1 and state.position.x > 2.0,"three steps")
	var jump := advance(state,0,4,0,true)
	check(jump.velocity.y > 0 and jump.position.y > 1.3,"jump from elevated support")
	state = advance(state,1,34)
	print("desc ",state.position)
	check(state.position.x > 5.4 and state.position.y == 0,"descend")
	boxes.reverse()
	state = advance(state,-1,58)
	check(state.position.x < 0 and state.position.y == 0,"reverse through rubble")
	var wall := AABB(Vector3(0.5,0,-4),Vector3(0.65,3,8))
	Movement.earth_walls[Vector2.ZERO] = [wall]
	state = advance(actor(),0.7,25,0.7)
	check(state.position.x <= 0.5 and state.position.z < -1.6,"slide diagonally along wall")
	state = advance(actor(),1,35,0,true)
	check(state.position.x <= 0.5, "no wall climbing")
	var distant := AABB(Vector3(0.5,0,-64),Vector3(0.65,3,8))
	Movement.earth_walls[Vector2(0,-60)] = [distant]
	state = advance(actor(0.4,0,-60),1,15)
	print("distant wall ",state.position)
	check(state.position.x <= 0.5,"geographic rounding at wall")
	state = advance(actor(0.51,0,-60),1,15)
	check(state.position.x <= 0.51,"a shifted wall cannot be crossed")
	state = advance(state,-1,4)
	check(state.position.x < 0.25,"escape from a shifted fragment")
	Movement.earth_walls.erase(Vector2(0,-60))
	var step := AABB(Vector3(0.5,0,-1),Vector3(1,0.48,2))
	Movement.earth_walls[Vector2.ZERO] = [step,AABB(Vector3(-1,2,-1),Vector3(3,0.2,2))]
	state = advance(actor(),1,15)
	check(state.position.x <= 0.5 and state.position.y == 0,"headroom required")
	Movement.earth_walls[Vector2.ZERO] = [step]
	state = advance(actor(0,0.08),1,6)
	check(state.position.x <= 0.5 and state.position.y < 0.08,"no step in midair")
	app._range = App.RangeView.new()
	root.add_child(app._range)
	app._range.transform = Transform3D(Basis(Vector3.UP,0.7), Vector3(17,5,4))
	Movement.earth_walls[Vector2.ZERO] = [wall]
	var safe := actor(0.49)
	check(app._guard_body(safe,actor(0.72)) == safe,"filter cannot move the head through the corner")
	app._update_step_view(0.0,1.0/60)
	app._update_step_view(0.48,1.0/60)
	check(app._step_offset < -0.30,"ease step up")
	for i in 24:
		app._update_step_view(0.48,1.0/60)
	check(absf(app._step_offset) < 0.001,"settled eye")
	for y in [1.75,1.02]:
		var origin := app._range.to_global(Vector3(0.49,1.60,0))
		var desired := app._range.to_global(Vector3(0.85,y,0.19))
		var limited := app._range.to_local(app._range_eye(origin,desired,0.145))
		check(limited.x > 0.49 and limited.x + 0.145 < 0.75,"lean and near plane")
	# The lunar landing pad shares local coordinates with the Earth range.
	app._m3_local_planar_position.x = App.MoonSite.X
	var lunar_eye := app._range.to_global(Vector3(0.85,1.60,0))
	var lunar_origin := app._range.to_global(Vector3(0.49,1.60,0))
	check(app._range_eye(lunar_origin,lunar_eye,0.145) == lunar_eye,"ignore Earth walls on Moon")
	app._m3_local_planar_position = Vector2.ZERO
	var ledge := actor(0.01,0.4)
	Movement.earth_walls[Vector2.ZERO] = [AABB(Vector3(-1,2.06,-1),Vector3(1,0.15,2))]
	check(app._guard_body(ledge,actor(-0.2,0.4)) == ledge, "near plane below an overhang")
	Movement.earth_walls.clear()
	var hill := App.Excavation.Hill.new()
	soil.field.hill = hill
	soil.hill = hill
	var cells := {Vector3i.ZERO:true,Vector3i.UP:true}
	hill.blocks.test = {"pose":Transform3D(Basis(Vector3.UP,0.25),Vector3(-16,0.125,-14)),
		"cells":cells,"center":Vector3.ZERO}
	state = advance(actor(-17,0,-14),1,10)
	print("block ",state.position)
	check(state.position.x > -16.1 and absf(state.position.y-0.5)<0.001,"two rotated rock cells")
	state = advance(state,1,18)
	print("left ",state.position)
	check(state.position.x > -14.4 and absf(soil.distance(soil.map.point(state.position.x,state.position.y,-14))) < Movement.CONTACT_M,"leave rock")
	# An actual edited hill row, two samples high, across a gallery.
	hill.blocks.clear()
	for i in range(-66,-61):
		for k in range(-81,-75):
			for j in [1,2]:
				hill.changes[Vector3i(i,40+j,k)] = -0.08
	soil.field._samples.clear()
	state = advance(actor(-17.7,0,-19.5),0.7,24)
	print("fold ",state.position)
	check(state.position.x > -16.1 and state.position.y > 0.45, "voxel fold")
	state = advance(state,0.7,21)
	state = advance(state,0,12)
	check(state.position.x > -14.7 and state.position.y < 0.02,"descend voxel fold")
	var lunar := App.Excavation.new()
	var session := preload("res://scripts/world/earth/hill/hill_session.gd").new()
	check(App.MoonSite.configure(session,lunar),"lunar soil")
	Movement.moon_floor = lunar
	var landing := advance(actor(App.MoonSite.X - 16,1.5,-6),0.7,6)
	check(is_equal_approx(landing.velocity.y,-0.162) and landing.position.x > App.MoonSite.X - 15.7,"lunar walk and gravity")
	check_opening()
	Movement.moon_floor = null
	Movement.earth_floor = null
	app._range.station.free()
	app._range.free()
	app.free()
	print("EARTH_TRAVERSAL ", "FAIL" if failed else "PASS", " comparisons=",comparisons)
	quit(int(failed))
