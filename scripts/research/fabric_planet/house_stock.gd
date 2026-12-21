extends "res://scripts/runtime/networked_gameplay/planet_duo/build_stock.gd"
const Home = preload("res://scripts/research/fabric_planet/house.gd")
const Plan = Home.Plan
var home := Home.new()
var packet := {}
var foundation := 0
var publications := 0
var initial_blocks := []


func setup(players: Array, items_per_player: int = 1) -> bool:
	if not super.setup(players,items_per_player):
		return false
	var spec := {"piece":"floor","cell":Rules.tile(Plan.ORIGIN),"deck":false,"turn":0}
	var result := super._construct(players[0],"build",spec,Plan.ORIGIN,false,0,[])
	if not result.ok:
		return false
	foundation = result.id
	home.setup(Plan.new())
	initial_blocks = home.barriers.duplicate()
	_publish()
	return true


func _publish() -> void:
	publications += 1
	packet = home.snapshot()


func audit() -> bool:
	return super.audit() and walls.has(foundation) and home.balanced() and (
		home.hp.count(0)==home.direct+home.lost+home.crushed)


func step_house() -> bool:
	if not home.tick():
		return false
	_publish()
	public_revision += 1
	return true


func projections(store: Dictionary, ship_x: float) -> Array:
	var rows := super.projections(store,ship_x)
	if is_same(store,walls):
		for row in rows:
			if row.id==foundation:
				row.house = packet.duplicate()
	return rows


func _construct(_p: String, kind: String, spec: Dictionary, pos: Vector2, deck: bool,
		_ship_x: float, bodies: Array) -> Dictionary:
	if kind!="build" or spec.size()!=3 or not spec.get("target") is int or (
			not spec.get("mass") is int or not spec.get("revision") is int):
		return _result(false,"Выберите цель")
	if home.phase!=Home.SLEEP or spec.revision!=home.revision:
		return _result(false,"Дождитесь остановки")
	var offset := pos-Plan.ORIGIN
	if deck or offset.length()>8.0:
		return _result(false,"Подойдите к дому")
	if spec.mass==-1 and spec.target==-1:
		# A player trapped in debris may reset from inside the room. Never
		# restore a pier on either player's current or in-flight position.
		for body in bodies:
			if Rules.blocked(initial_blocks,body):
				return _result(false,"Отойдите от стены")
		home.reset()
	elif not home.fire(Vector3(offset.x,1.18,offset.y),spec.target,spec.mass):
		return _result(false,"Выберите другую цель")
	_publish()
	return _result(true,"Дом восстановлен" if spec.mass==-1 else "Выстрел",foundation)
