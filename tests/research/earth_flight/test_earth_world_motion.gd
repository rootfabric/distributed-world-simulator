extends SceneTree

const Map = preload("res://scripts/world/earth/earth_voxel_map.gd")
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
var motor: Movement
var failed := false

class Surface extends Field:
	var revision := 1


func check(ok: bool, note: String) -> void:
	if not ok:
		failed = true
		push_error(note)


func advance(pos: Dictionary, vx: float, vz: float, jump: bool, ticks: int) -> Dictionary:
	var state := {"position":pos, "velocity":{"x":0.0,"y":0.0,"z":0.0}, "last_input_sequence":0}
	for i in ticks:
		var input := {"move_x":vx, "move_z":vz, "jump_pressed":jump and state.position.y < 0.0, "sprint":false}
		var result := motor.apply_fixed_tick(state, i+1, input, 1.0/60.0)
		check(result.success, "tick")
		state = result.details.player
	return state.position


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP","1")
	motor = Movement.new()
	var field := Surface.new()
	var map: Map = field.map
	Movement.earth_floor = field
	for geo in [Vector2(22.4,136.4), Vector2(-82.1, 89.3), Vector2(55.0,70.0), Vector2(1.0,-179.9)]:
		var chart := map.geographic(geo.x, geo.y)
		var frame := map.basis(chart.x, chart.y)
		check(frame.is_conformal() and absf(frame.determinant()-1.0)<1e-9, "tangent basis")
		for h in [0.0,-5.5,-1000.,-2000000.]:
			var point := map.point(chart.x,h,chart.y)
			var back := map.inverse(point)
			check(back.distance_to(Vector3(chart.x,h,chart.y)) < 1e-6, "round trip")
		var before := map.point(chart.x,0,chart.y)
		var walked := advance({"x":chart.x,"y":0.0,"z":chart.y},1,0,false,60)
		check(absf((map.point(walked.x,walked.y,walked.z)-before).dot(frame.x)-6.0)<0.01,"east speed")
	# A contact error smaller than the surface tolerance must not latch
	# the player in the "waiting for pages" branch on the last slope step.
	var exit := advance({"x":500.0,"y":-0.0005,"z":0.0},1,0,false,10)
	check(exit.x > 500.9 and exit.y == 0.0, "leave slope")
	var unloaded := advance({"x":500.0,"y":-1000.0,"z":0.0},1,0,false,10)
	check(unloaded.y == -1000.0, "do not snap out of an unloaded shaft")
	var dirty := {}
	for i in range(21):
		field.add_cut(Vector3(0.0,420.0-580.0*i,0.0),dirty)
	var shaft := advance({"x":0.0,"y":0.0,"z":0.0},0,0,false,180)
	print("shaft ",shaft)
	check(absf(shaft.y + 12.18)<0.002,"deep shaft")
	var climbed := advance(shaft,0,-0.63,true,230)
	print("climbed ",climbed)
	check(absf(climbed.y)<0.002 and climbed.z>2.0,"climb and leave")
	var station := map.geographic(-25.0,135.0)
	var start := map.point(station.x,-2000,station.y)
	var axes := map.basis(station.x, station.y)
	for i in 11:
		field.add_cut(((start + axes.y + axes.x*i*0.5)*1000.).round(),dirty)
	var tunnel := advance({"x":station.x,"y":-2000.0,"z":station.y},0,0,false,25)
	var jump := advance(tunnel,0,0,true,30)
	check(absf(jump.y+1999.82)<0.002,"solid ceiling")
	var stopped := advance(tunnel,1,0,false,100)
	var end := map.point(stopped.x,stopped.y,stopped.z)
	print("tunnel ",(end-start).dot(axes.x)," rise ",jump.y - tunnel.y)
	check((end-start).dot(axes.x)>4.9 and (end-start).dot(axes.x)<6.0,"solid end")
	Movement.earth_floor = null
	print("EARTH_WORLD_MOTION ", "FAIL" if failed else "PASS")
	quit(int(failed))
