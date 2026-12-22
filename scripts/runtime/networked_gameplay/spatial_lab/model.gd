extends RefCounted

const Address = preload("res://scripts/simulation/spatial/simulation_cell_address.gd")
const SIDE := 100

static func seed(key: String, count: int, players: Dictionary, planet := "earth") -> Dictionary:
	var xy := key.split("-")
	var x := int(xy[0])
	var y := int(xy[1])
	var path := []
	for bit in [2, 1, 0]:
		path.append(((x >> bit) & 1) + 2 * ((y >> bit) & 1))
	var address := Address.create("main", "mine", planet, "surface", 1, "face-0", path)
	if not Address.validate(address).success:
		return {}
	# Identity = stable cell address + slot. Two signed lanes per body encode
	# millimetre position and direction. The lab keeps loose ore inside each bin.
	var bodies := PackedInt32Array()
	bodies.resize(count * 2)
	for i in bodies.size():
		bodies[i] = (i * 7187 + x * 97 + y * 233) % 99999 + 1
	return {"id": key, "address": address.cell_id, "tick": 0, "players": players,
		"dug": 0, "walls": 0, "boxes": [], "bodies": Marshalls.raw_to_base64(bodies.to_byte_array())}

static func step_bodies(bodies: PackedInt32Array) -> void:
	for i in bodies.size():
		var pos := bodies[i] + 37 + i % 109
		if pos > 100000:
			pos -= 200000
		bodies[i] = pos

static func apply_input(cell: Dictionary, actor: String, cmd: Dictionary) -> String:
	var p: Dictionary = cell.players[actor]
	if int(cmd.seq) != int(p.last_input_sequence) + 1:
		return "SEQUENCE_ERROR"
	p.last_input_sequence = int(cmd.seq)
	p.last_operation_id = actor + "/" + str(int(cmd.seq))
	p.x = clampi(int(p.x) + clampi(int(cmd.dx), -1, 1) * 8, 0, 799)
	p.y = clampi(int(p.y) + clampi(int(cmd.dy), -1, 1) * 8, 0, 399)
	if p.timer > 0:
		p.timer -= 1
		if p.timer == 0:
			p.kits += 1
			p.crafted += 1
	# Interaction is evaluated in the original cell before exiting on this tick.
	match cmd.action:
		"dig":
			cell.dug += 1
			p.ore += 1
		"craft":
			if p.ore < 2 or p.timer > 0:
				return "BUSY"
			p.ore -= 2
			p.timer = 23
		"build":
			if p.kits < 1:
				return "MISSING_KIT"
			cell.walls += 1
			p.kits -= 1
		"box":
			if p.box != "":
				cell.boxes.append(p.box)
				p.box = ""
			elif not cell.boxes.is_empty():
				p.box = cell.boxes.pop_back()
			else:
				return "EMPTY"
		"move":
			pass
		_:
			return "INVALID"
	return "APPLIED"
