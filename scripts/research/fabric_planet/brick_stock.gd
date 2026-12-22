extends "res://scripts/runtime/networked_gameplay/planet_duo/build_stock.gd"

const Wall = preload("res://scripts/research/fabric_planet/brick_wall.gd")
var wall := Wall.new()
var foundation := 0
var packet := {}
var publications := 0


func setup(players: Array, items_per_player: int = 1) -> bool:
	if not super.setup(players,items_per_player):
		return false
	var plan := {"piece":"floor","cell":Vector2i(Wall.ORIGIN),"deck":false,"turn":0}
	var base := super._construct(players[0],"build",plan,Wall.ORIGIN,false,0,[])
	foundation = base.id
	_publish_wall()
	return base.ok


func audit() -> bool:
	if not super.audit() or not wall.balanced() or not walls.has(foundation):
		return false
	for i in wall.count:
		if (wall.hp[i]==0) != wall.rubble.has(i):
			return false
	return true


func _publish_wall() -> void:
	publications += 1
	# Poses for missing bricks, in original row order. Keep settled bricks in
	# the snapshot for new observers. No private materials or player commands.
	var poses := PackedByteArray()
	poses.resize(8*wall.rubble.size())
	var idx := 0
	if not poses.is_empty():
		for i in wall.count:
			if not wall.hp[i]:
				var p: Vector4 = wall.rubble[i]
				for axis in 4:
					poses.encode_s16(idx,clampi(roundi(p[axis]*1000),-32768,32767))
					idx += 2
	packet = {"age":wall.age,"revision":wall.revision,"phase":wall.phase,"preset":wall.preset,
		"ball":wall.shot if wall.phase == Wall.SHOT else Vector3.ZERO,"hp":wall.hp.duplicate(),
		"poses":poses,"direct":wall.direct,"lost":wall.unsupported,"crushed":wall.overloaded,
		"hits":wall.impacts,"miss":wall.misses,"bakes":wall.bakes,"usec":wall.last_bake_us,
		"energy":roundi(wall.last_energy)}


func projections(store: Dictionary, ship_x: float) -> Array:
	var rows := super.projections(store,ship_x)
	if is_same(store,walls):
		for row in rows:
			row.bricks = packet.duplicate()
	return rows


func step_wall() -> bool:
	if not wall.tick():
		return false
	_publish_wall()
	public_revision += 1
	return true


func _construct(_p: String, kind: String, spec: Dictionary, pos: Vector2, deck: bool,
		_ship_x: float, bodies: Array) -> Dictionary:
	if kind != "build" or spec.size() != 3 or not spec.get("target") is int or (
			not spec.get("mass") is int or not spec.get("revision") is int):
		return _result(false,"Выберите цель")
	if wall.phase != Wall.SLEEP or spec.revision != wall.revision:
		return _result(false,"Дождитесь остановки")
	var offset := pos-Wall.ORIGIN
	if deck or offset.length() > 7.0 or offset.y < 1.0:
		return _result(false,"Стреляйте с площадки перед стеной")
	if spec.mass == -1 and spec.target == -1:
		var zone := Rect2(Wall.ORIGIN-Vector2(2.46,0.07),Vector2(4.92,0.14)).grow(Rules.RADIUS)
		for body in bodies:
			if zone.has_point(body):
				return _result(false,"Освободите место стены")
		wall.reset()
	elif not wall.fire(Vector3(offset.x,1.1,offset.y),spec.target,spec.mass):
		return _result(false,"Цель вне стены")
	_publish_wall()
	return _result(true,"Кладка восстановлена" if spec.mass == -1 else "Выстрел",foundation)
