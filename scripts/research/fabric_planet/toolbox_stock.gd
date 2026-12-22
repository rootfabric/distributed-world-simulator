extends "res://scripts/research/fabric_planet/chest_stock.gd"

const Box = preload("res://scripts/research/fabric_planet/toolbox.gd")
var tools := {}
var hand := {}


func setup(players: Array, items_per_player: int = 1) -> bool:
	for p in players:
		tools[p] = []
	return super.setup(players,items_per_player)


func _new_chest(kit: Dictionary) -> Chest:
	return Box.new(kit)


func _ceiling(id: int) -> float:
	# Same conservative bracket plane as the workshop. A small lid may
	# clear it through the full arc, including when mounting a shelf later.
	var dim: Vector3i = stands[id].dims
	var base_y := 0.022 if platforms[id].damage >= Physics.FAILURE_TICKS else 0.105
	var rim := (dim.z+8)*0.01
	var length := (dim.y+8)*0.01
	var gap := Lid.BRACKET_BOTTOM-base_y-rim-Lid.HALF_THICKNESS
	return minf(Lid.OPEN,asin(clampf(gap/length,0,1)))


func _contained_items() -> Array:
	var result := super._contained_items()
	for tray in hand.values():
		result.append_array(Box.tokens(tray))
	for inventory in tools.values():
		for tool in inventory:
			result.append(tool.item)
	return result


func _carried_kg(p: String) -> float:
	return super._carried_kg(p) + tools[p].size()*Physics.unit_kg() + (
		Box.weight(hand[p]) if hand.has(p) else 0.0)


func _manifest(piece: Dictionary) -> Dictionary:
	var result := {"id":piece.item.id,"kind":piece.kind,"clips":[]}
	for clip in piece.clips:
		result.clips.append({} if clip.is_empty() else {"id":clip.item.id,"kind":clip.kind})
	return result


func storage_view(p: String, pos: Vector2, deck: bool, ship_x: float) -> Dictionary:
	var out := super.storage_view(p,pos,deck,ship_x)
	out.tray = _manifest(hand[p]) if hand.has(p) else {}
	out.tools = []
	for tool in tools[p]:
		out.tools.append(_manifest(tool))
	for id in out.nearby:
		var box: Box = stands.get(id)
		if not box or not box.accessible():
			continue
		var entry: Dictionary = out.nearby[id]
		entry.pieces = {}
		for at in box.mounts:
			entry.pieces[at] = _manifest(box.mounts[at])
		entry.inertia = box.load_at_base().inertia
		entry.fixed = box.rigid.count
		entry.line_id = box.partition.get("id",0)
	return out


func advance_platforms() -> Array:
	for id in stands:
		if stands[id].slide(Regions.STEP):
			_touch(platforms[id])
			public_revision += 1
	return super.advance_platforms()


func _construct(p: String, kind: String, spec: Dictionary, pos: Vector2,
		deck: bool, ship_x: float, bodies: Array) -> Dictionary:
	var id = spec.get("id")
	if kind == "remove" and (spec.has("chest") or spec.has("fit") or spec.has("move")):
		return _result(false,"Некорректная команда разборки")
	if kind == "build" and spec.has("fit"):
		return _fit(p,spec,pos,deck,ship_x)
	if id is int and stands.has(id):
		var box: Box = stands[id]
		if spec.has("move") or spec.get("chest") in ["put","take","tall","wheels"]:
			return _result(false,"Используйте монтажное меню")
		if box.lean and spec.has("chest"):
			return _result(false,"Сначала выровняйте ящик")
		if spec.get("chest") == "salvage" and (box.boundary or not box.mounts.is_empty()):
			return _result(false,"Сначала освободите корпус")
	if spec.get("work") == "mount" and id is int and sockets.has(id) and walls[id].plan.piece == "wall":
		for key in stands:
			if stands[key].lean and _overhang(key,walls[id].plan):
				return _result(false,"Сначала выровняйте ящик")
	var result := super._construct(p,kind,spec,pos,deck,ship_x,bodies)
	if kind == "build" and result.ok and spec.get("chest") == "lid" and stands[id].lid != null:
		var lid: Lid = stands[id].lid
		lid.width = (stands[id].dims.y+8)*0.01
		lid.inertia = lid.mass*lid.width*lid.width/3.0
	return result


func _get_tool(p: String, kind: String) -> Dictionary:
	for tool in tools[p]:
		if tool.kind == kind:
			tools[p].erase(tool)
			return tool
	if bags[p].scrap.is_empty():
		return {}
	return Box.make_piece(kind,bags[p].scrap.pop_back())


func _fit(p: String, req: Dictionary, pos: Vector2, deck: bool, ship_x: float) -> Dictionary:
	if req.size() != 8 or not req.get("id") is int or not stands.has(req.id) or (
			not req.get("revision") is int or not req.get("change") is int or
			not req.fit is String or not req.get("at") is Vector2i or
			not req.get("tool") is String or req.tool not in Box.TOOLS or
			not req.get("turn") is bool or not req.get("dims") is Vector3i):
		return _result(false,"Проверьте команду монтажа")
	var id: int = req.id
	if not _reachable(id,pos,deck,ship_x):
		return _result(false,"Подойдите к ящику")
	var platform: Dictionary = platforms[id]
	if platform.revision != req.revision or bags[p].change != req.change:
		return _result(false,"Состав изменился. Повторите выбор")
	var box: Box = stands[id]
	var error := ""
	if req.fit in ["left","right","level"]:
		if req.fit != "level" and (_has_shelf(id) or (
				box.lid != null and not box.lid.locked and box.lid.stop != "prop")):
			return _result(false,"Нужны свободный верх и подпорка или засов")
		box.incline({"left":-1,"right":1,"level":0}[req.fit])
	elif box.lean:
		return _result(false,"Выровняйте ящик для монтажа")
	elif not box.accessible():
		return _result(false,"Поднимите крышку")
	else:
		error = _edit(p,box,req,pos,deck,ship_x)
		if error != "":
			return _result(false,error)
		box.compile_frame()
	_touch(platform)
	platform.extra_kg = box.load_at_base().kg
	return _result(true,"Готово",id)


func _edit(p: String, box: Box, req: Dictionary, pos: Vector2, deck: bool, ship_x: float) -> String:
	var scrap: Array = bags[p].scrap
	var at: Vector2i = req.at
	match req.fit:
		"resize":
			if box.lid != null or box.boundary or not box.mounts.is_empty():
				return "Снимите крышку и освободите корпус"
			if not Box.size_ok(req.dims):
				return "Размер вне пределов помоста"
			box.dims = req.dims
		"assemble":
			if hand.has(p):
				return "Уже есть кассета"
			var kit := _kit(p,pos,deck,ship_x)
			if kit.is_empty():
				return "Нужны комплект или две единицы лома"
			hand[p] = Box.make_piece("tray",kit)
		"unpack":
			if not hand.has(p):
				return "Кассета не найдена"
			for tool in hand[p].clips:
				if not tool.is_empty():
					tools[p].append(tool)
			bags[p].kit.append(hand[p].item)
			hand.erase(p)
		"clip":
			if not hand.has(p) or at.x not in [0,1]:
				return "Нет такого гнезда"
			var clips: Array = hand[p].clips
			if clips[at.x].is_empty():
				var tool := _get_tool(p,req.tool)
				if tool.is_empty():
					return "Нужна единица лома"
				clips[at.x] = tool
			else:
				tools[p].append(clips[at.x])
				clips[at.x] = {}
		"undivide":
			if not box.boundary:
				return "Перегородка уже снята"
			scrap.append(box.partition)
			box.partition = {}
			box.boundary = 0
		"divide":
			if box.boundary:
				return "Сначала снимите перегородку"
			if at.x < 1 or at.x >= Box.grid(box.dims).x or scrap.is_empty():
				return "Выберите внутреннюю границу. Нужна единица лома"
			for origin in box.mounts:
				if Box.crosses(at.x,box.region(origin)):
					return "Перегородка пересекает деталь"
			box.partition = scrap.pop_back()
			box.boundary = at.x
		"remove","fasten":
			var origin := box.find_origin(at)
			if not box.mounts.has(origin):
				return "Выберите деталь"
			var part: Dictionary = box.mounts[origin]
			if req.fit == "fasten":
				if part.kind != "holder" or not part.clips[0].is_empty():
					return "Выберите пустой держатель"
				var tool := _get_tool(p,req.tool)
				if tool.is_empty():
					return "Нужна единица лома"
				part.clips[0] = tool
			elif part.kind == "holder" and not part.clips[0].is_empty():
				tools[p].append(part.clips[0])
				part.clips[0] = {}
			else:
				if part.kind == "tray":
					if hand.has(p):
						return "Освободите место для кассеты в рюкзаке"
					hand[p] = part
				elif part.kind in Box.TOOLS:
					tools[p].append(part)
				else:
					scrap.append(part.item)
				box.mounts.erase(origin)
		"scrap","loose","holder","tray":
			var kind: String = req.tool if req.fit == "loose" else req.fit
			if not box.fits(at,{"kind":kind,"turn":req.turn}):
				return "Не помещается. Проверьте границу и поворот"
			var part: Dictionary
			if kind == "tray":
				if not hand.has(p):
					return "Сначала соберите кассету"
				part = hand[p]
				hand.erase(p)
			elif kind in Box.TOOLS:
				part = _get_tool(p,kind)
				if part.is_empty():
					return "Нужна единица лома"
			else:
				if scrap.is_empty():
					return "Нет лома"
				part = Box.make_piece(kind,scrap.pop_back())
			part.turn = req.turn
			box.mounts[at] = part
		_:
			return "Нет такой операции"
	return ""
