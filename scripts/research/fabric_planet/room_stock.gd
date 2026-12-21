extends "res://scripts/runtime/networked_gameplay/planet_duo/build_stock.gd"

const Frame = preload("res://scripts/research/fabric_planet/room_frame.gd")
const LOAD := 5
var frame := Frame.new()
var foundation := 0


func setup(players: Array, items_per_player: int = 1) -> bool:
	if not super.setup(players,items_per_player):
		return false
	var plan := {"piece":"floor","cell":Vector2i(Frame.ORIGIN),"deck":false,"turn":0}
	var base := super._construct(players[0],"build",plan,Frame.ORIGIN,false,0,[])
	foundation = base.id
	return base.ok


func _contained_items() -> Array:
	var result := []
	for b in frame.cells.values():
		result.append(b.item)
		result.append_array(b.cargo)
	return result


func audit() -> bool:
	if not super.audit() or not frame.valid or not walls.has(foundation):
		return false
	for p in frame.cells:
		var b: Dictionary = frame.cells[p]
		if not Frame.inside(p) or b.item.kind != "scrap" or b.cargo.size() not in [0,LOAD]:
			return false
	return true


func report() -> Dictionary:
	var blocks := PackedInt32Array()
	for p in frame.cells:
		var b: Dictionary = frame.cells[p]
		blocks.append_array(PackedInt32Array([p.x,p.y,p.z,b.joint,b.damage,b.cargo.size(),
			roundi(b.ratio*1000),roundi(b.drop*1000),b.group if b.ruin else -1]))
	return {"revision":frame.version,"blocks":blocks,"failed":frame.failures,"repairs":frame.repairs,
		"falling":frame.falls.size(),"groups":frame.groups.size(),"fragments":frame.lifts,
		"mass":frame.mass,"force":frame.reaction,"peak":frame.peak,"cuts":frame.severed.size()}


func projections(store: Dictionary, ship_x: float) -> Array:
	var rows := super.projections(store,ship_x)
	if is_same(store,walls):
		for row in rows:
			row.room = report()
	return rows


static func footprint(p: Vector3i) -> Rect2:
	return Rect2(Frame.world(p)-Vector2.ONE*Frame.PITCH*0.5,Vector2.ONE*Frame.PITCH).grow(Rules.RADIUS)


func barriers() -> Array:
	var result := []
	for p in frame.cells:
		var b: Dictionary = frame.cells[p]
		if b.ruin and b.group == 0:
			continue
		if p.y*Frame.PITCH-b.drop < 1.88:
			result.append(footprint(p))
	return result


func _occupied(p: Vector3i, bodies: Array) -> bool:
	if p.y*Frame.PITCH >= 1.88:
		return false
	for actor in bodies:
		if footprint(p).has_point(actor):
			return true
	return false


func _clear(at: Vector3i, bodies: Array) -> bool:
	if frame.cells.has(at) or _occupied(at,bodies):
		return false
	for cell in frame.cells:
		var b: Dictionary = frame.cells[cell]
		if b.ruin and b.group > 0 and cell-Vector3i.UP*roundi(b.drop/Frame.PITCH) == at:
			return false
	var below := at+Vector3i.DOWN
	return not frame.intact(below) or frame.cells[below].cargo.is_empty()


func _construct(p: String, kind: String, spec: Dictionary, pos: Vector2, deck: bool,
		_ship_x: float, bodies: Array) -> Dictionary:
	if kind != "build" or spec.size() != 3 or not spec.get("cell") is Vector3i or (
			not spec.get("tool") is int or not spec.get("revision") is int):
		return _result(false,"Выберите инструмент")
	var at: Vector3i = spec.cell
	if deck or not Frame.inside(at) or Frame.world(at).distance_to(pos) > Rules.REACH:
		return _result(false,"Подойдите к площадке")
	if spec.revision != frame.version:
		return _result(false,"Конструкция изменилась")
	if not frame.falls.is_empty():
		return _result(false,"Дождитесь остановки обломков")
	var scrap: Array = bags[p].scrap
	var b: Dictionary = frame.cells.get(at,{})
	var tool: int = spec.tool
	if tool == 6:
		if not frame.dirty() or at != Vector3i.ZERO or Frame.ORIGIN.distance_to(pos) > 3.5:
			return _result(false,"Ремонт у центра площадки")
		for cell in frame.cells:
			if _occupied(cell,bodies):
				return _result(false,"Освободите место ремонта")
		# Removed parts were returned to a bag. Restoring the remaining
		# shapes must not launch the same unsupported fragment a second time.
		var preview := Frame.new()
		preview.cells = frame.cells.duplicate(true)
		preview.restore()
		if not preview.valid or not preview.falls.is_empty():
			return _result(false,"Нет опоры · разберите обломки ПКМ")
		frame.restore()
		return _result(true,"Восстановлены исходные блоки",foundation)
	if tool == 7:
		# One atomic column under the selected lintel. No allocation on refusal.
		if not frame.intact(at) or at.y < 1 or scrap.size() < at.y or frame.cells.size()+at.y > Frame.MAX_BLOCKS:
			return _result(false,"Выберите перекрытие и подготовьте материалы")
		for y in at.y:
			if not _clear(Vector3i(at.x,y,at.z),bodies):
				return _result(false,"Освободите место под подпоркой")
		for y in at.y:
			frame.cells[Vector3i(at.x,y,at.z)] = Frame.block(scrap.pop_back(),Frame.BOLT)
	elif tool in [0,1,2]:
		if not _clear(at,bodies) or frame.cells.size() >= Frame.MAX_BLOCKS:
			return _result(false,"Место занято")
		if scrap.is_empty():
			return _result(false,"Нужен материал")
		var supported := at.y == 0 or frame.intact(at+Vector3i.DOWN)
		if tool != Frame.DRY:
			for dir in [Vector3i.LEFT,Vector3i.RIGHT,Vector3i.FORWARD,Vector3i.BACK,Vector3i.UP]:
				var other: Vector3i = at+dir
				if frame.intact(other) and frame.cells[other].joint != Frame.DRY:
					supported = true
		if not supported:
			return _result(false,"Нужна опора или связь по грани")
		frame.cells[at] = Frame.block(scrap.pop_back(),tool)
	elif b.is_empty():
		return _result(false,"Наведите на блок")
	elif tool == 5:
		# Disassembly, unlike impact, returns the actual items to the bag.
		scrap.append(b.item)
		scrap.append_array(b.cargo)
		frame.cells.erase(at)
		for link in frame.severed.keys():
			if at in link:
				frame.severed.erase(link)
	elif b.ruin:
		return _result(false,"Обломок · H для ремонта")
	elif tool == 3:
		if b.cargo.is_empty():
			if scrap.size() < LOAD or frame.cells.has(at+Vector3i.UP):
				return _result(false,"Нужны свободный верх и 5 материалов")
			for i in LOAD:
				b.cargo.append(scrap.pop_back())
		else:
			scrap.append_array(b.cargo)
			b.cargo.clear()
	elif tool == 4:
		frame.hit(at)
		return _result(true,"Удар по блоку",foundation)
	else:
		return _result(false,"Неизвестный инструмент")
	frame.compile()
	return _result(true,"Сборка №%d" % frame.version,foundation)
