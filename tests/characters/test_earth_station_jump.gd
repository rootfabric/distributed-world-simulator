extends SceneTree

const Move = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Station = preload("res://scripts/world/earth/earth_station.gd")

func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP","1")
	Move.earth_floor = Soil.new()
	var station := Station.new()
	station.setup(true)
	station.sync(15)
	var failed := false
	for target in [Station.chest_position(0),Station.TABLES[0],Station.TABLES[1]]:
		var chest: bool = target.y > 0
		var edge: float = (Station.SIZE.z if chest else Station.TABLE.z)*0.5 + 0.25
		var mover := Move.new()
		var row := {"position":{"x":target.x,"y":0.0,"z":target.z + edge + 0.01}}
		var peak := 0.0
		for tick in range(1,100):
			var result := mover.apply_fixed_tick(row,tick,{"jump_pressed":tick==1,"move_z":0.26 if tick < 39 else 0.0,"sprint":false},1.0/60.0)
			row = result.details.player
			peak = maxf(peak,row.position.y)
		print("jump ",target," peak=",peak," landing=",row.position)
		var top: float = Station.SIZE.y if chest else Station.TABLE.y
		if absf(peak-Move.HEAD_M*2/3) > 0.06 or absf(row.position.y-top)>0.01:
			failed = true
	# Workshop groups can be much larger than the default six-metre bin.
	var key := Vector2(30,0)
	var far_end := AABB(Vector3(10,0,0), Vector3.ONE)
	if not Move.solid_box(Move.walking_box(far_end)).is_equal_approx(far_end):
		push_error("clearance changed the physical extent")
		failed = true
	Move.earth_walls[key] = [far_end]
	Move.earth_wall_radius[key] = 21.0
	if not Move.nearby_solids(far_end).has(far_end):
		push_error("missing distant workshop obstacle")
		failed = true
	Move.earth_walls.erase(key)
	Move.earth_wall_radius.erase(key)
	station.free()
	Move.earth_floor = null
	quit(int(failed))
