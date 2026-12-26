extends SceneTree
const Move = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const A := Vector3(6620924.024739,-0.0112,-1755815.069608)
const B := Vector3(-30418.752679,0,145785.371935)
var movement := Move.new()


func step(p: Vector3, travel: Vector2) -> Vector3:
	var old := {"position":{"x":p.x,"y":p.y,"z":p.z}, "velocity":{"y":0.0}}
	var next := {"position":{"x":p.x+travel.x,"y":0.0,"z":p.z+travel.y},"velocity":{"x":0.0,"y":0.0,"z":0.0}}
	movement.project_excavation(old,next,{},1.0/60)
	return Vector3(next.position.x,next.position.y,next.position.z)


func _initialize() -> void:
	var soil := Soil.new()
	Move.earth_floor = soil
	var chart = soil.map
	chart._planet_enabled = true
	var world := preload("res://scripts/world/earth/earth_flight_world.gd").new()
	world.planet_chart = chart
	for p in [A,B]:
		var n: Vector3 = chart.direction(p.x,p.z)
		var base: float = chart.surface(chart.anchor.transposed()*n)
		var raw: float = chart._dem.get_surface_height(n)
		print("SITE ",rad_to_deg(asin(n.y))," ",rad_to_deg(atan2(-n.z,n.x))," overlay=",base-raw)
		soil.timber_obstacles = [AABB(Vector3(p.x+.22,0,p.z-.2),Vector3(.5,5,.5))]
		assert(absf(world.get_surface_point(n).length() - chart.RADIUS - base) < 0.0001)
		if p == B:
			assert(base - raw > 1.0)
		var recovered := step(p, Vector2(0,.1))
		assert(recovered.z > p.z + .09 and absf(recovered.y) < .001)
		if p == A:
			soil._pending_revision = 1
			assert(step(p, Vector2(0,.1)) == p)
			soil._pending_revision = -1
			var deep := Vector3(p.x,-1.0,p.z)
			assert(step(deep, Vector2(0,.1)) == deep)
		for axis in [Vector2.UP,Vector2.DOWN,Vector2.LEFT]:
			var start := Vector3(p.x,0,p.z)
			var at := start
			for i in 4:
				at = step(at, axis*.1)
				assert(absf(at.y) < .001)
			assert(start.distance_to(at) > .3)
	world.free()
	print("PLANET_FOOTING_UNIT_PASS")
	Move.earth_floor = null
	quit()
