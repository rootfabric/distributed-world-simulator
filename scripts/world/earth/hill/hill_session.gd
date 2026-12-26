extends RefCounted
## One authority in the Earth physics space. Replicas receive atomic terrain
## snapshots on RESYNC, then pose-only packets for the same revision.
const Reset = preload("../earth_reset.gd")
const Hill = preload("hill_field.gd")
const Rock = preload("rock_body.gd")
const Stone = preload("stone.gdshader")
const M = Hill.Materials
const Harvest = preload("../earth_harvest.gd")
var inventory_graph
var outbox := {}
const KEYS := ["revision","gravity","accounts","changes","placed","packing","cracks","flex","blocks","receipt"]
const LIMIT := 16777216
const SLICE := 4200
var h := Hill.new()
var root: Node3D
var bodies := {}
var path := ""
var authoritative := false
var stone := ShaderMaterial.new()
var _buffer := PackedByteArray()
var _last_frame := PackedByteArray()
var _last_save := 0
var _serial := {}
var _next := {}
var _active := false
var save_error := false
var occupied := false
var contacts := 0
var pairs := 0


# Read-only projection. The terrain receipt remains the sole source for backfill.
func backpack(actor: String) -> Dictionary:
	var result := {}
	for room in Hill.CENTERS.size():
		var counts: Dictionary = h.accounts.get(actor + "/" + str(room), {})
		for id in counts:
			var units := int(counts[id])
			if units <= 0:
				continue
			if not result.has(id):
				result[id] = {"label":M.TYPES[id].label, "units":0, "kg":0.0, "litres":0.0}
			var row: Dictionary = result[id]
			row.units += units
			row.kg += M.mass_kg(id, units, Hill.CELL_VOLUME)
			row.litres += units * Hill.CELL_VOLUME * 1000.0
	return result


func setup(soil, parent: Node3D = null, folder := "") -> bool:
	stone.shader = Stone
	stone.set_shader_parameter("lunar",h.lunar)
	authoritative = parent != null
	root = parent
	h.seed()
	if authoritative and not folder.is_empty():
		path = folder.trim_suffix("/").trim_suffix("\\") + ".hill-v1"
		if FileAccess.file_exists(path):
			var bytes := FileAccess.get_file_as_bytes(path)
			if not _decode(bytes):
				return false
	soil.install_hill(h)
	_sync()
	return true


func migrate_stock(actor: String) -> void:
	var delta := {}
	for room in Hill.CENTERS.size():
		var account := actor + "/" + str(room)
		for id in h.accounts.get(account, {}):
			var key := Harvest.mineral(id)
			delta[key] = delta.get(key, 0) + h.accounts[account][id]
		h.accounts.erase(account)
	if not delta.is_empty():
		Harvest.stage(outbox, actor, "hill", delta)
		save_error = not _save()


func _encode(include_outbox := false) -> PackedByteArray:
	var state := {"format":"moon-hill-v1" if h.lunar else "earth-hill-v1"}
	for key in KEYS:
		state[key] = h.get(key)
	if include_outbox:
		state["outbox"] = outbox
	return var_to_bytes(state).compress(FileAccess.COMPRESSION_DEFLATE)


func _decode(bytes: PackedByteArray) -> bool:
	if bytes.is_empty() or bytes.size() > LIMIT:
		return false
	var raw := bytes.decompress_dynamic(LIMIT,FileAccess.COMPRESSION_DEFLATE)
	var state = bytes_to_var(raw)
	if not state is Dictionary or state.get("format") != ("moon-hill-v1" if h.lunar else "earth-hill-v1") or not state.has_all(KEYS):
		return false
	for key in KEYS:
		if typeof(h.get(key)) != typeof(state[key]):
			return false
	if h.lunar and state.gravity != 1.62:
		return false
	if state.revision < 0 or state.gravity not in Reset.GRAVITY.values():
		return false
	for q in state.changes:
		if not q is Vector3i or not state.changes[q] is float or not is_finite(state.changes[q]):
			return false
	for q in state.placed:
		if not M.TYPES.has(state.placed[q]) or state.changes.get(q,1.0) >= 0:
			return false
	for name in ["packing","cracks","flex"]:
		for q in state[name]:
			var n = state[name][q]
			if not q is Vector3i or typeof(n) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(n):
				return false
	for owner in state.accounts:
		var counts = state.accounts[owner]
		if not owner is String or not counts is Dictionary:
			return false
		for id in counts:
			if not M.TYPES.has(id) or not counts[id] is int or counts[id] <= 0:
				return false
	for id in state.blocks:
		var b = state.blocks[id]
		if not b is Dictionary or not b.has_all(["pose","cells","id","units","mass","spin","v","center","dense","inertia","room"]):
			return false
		if not M.TYPES.has(b.id) or not b.pose is Transform3D or not b.pose.is_finite() or not b.mass is float or not is_finite(b.mass) or b.mass <= 0:
			return false
		if not b.cells is Dictionary or b.cells.is_empty() or not b.room is int or b.room < 0 or b.room >= Hill.CENTERS.size():
			return false
		for name in ["v","spin","center","inertia"]:
			if not b[name] is Vector3 or not b[name].is_finite():
				return false
		var count := 0
		for q in b.cells:
			if not q is Vector3i or not b.cells[q] is int or b.cells[q] < 1:
				return false
			count += b.cells[q]
		if count != b.units or not is_equal_approx(b.mass,M.mass_kg(b.id,count,Hill.CELL_VOLUME)):
			return false
	for key in KEYS:
		h.set(key,state[key])
	outbox = state.get("outbox", {})
	return true


func _save() -> bool:
	if path.is_empty():
		return true
	var data := _encode(true)
	var file := FileAccess.open(path+".tmp",FileAccess.WRITE)
	if file == null or not file.store_buffer(data):
		return false
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok and DirAccess.rename_absolute(path+".tmp",path) == OK


func _capture() -> void:
	if not authoritative:
		return
	contacts = 0
	pairs = 0
	for id in bodies:
		var b: Rock = bodies[id]
		b.record(h.blocks[id])
		contacts += b.contacts
		pairs += b.rock_contacts


func _sync() -> void:
	if not is_instance_valid(root):
		return
	for id in bodies.keys():
		if not is_instance_valid(bodies[id]):
			bodies.erase(id)
		elif not h.blocks.has(id):
			bodies[id].free()
			bodies.erase(id)
	for id in h.blocks:
		var piece: Dictionary = h.blocks[id]
		if not bodies.has(id):
			var body := Rock.new()
			body.setup(id,piece,h.gravity,stone)
			if authoritative:
				body.set_meta("earth_pile",true)
				bodies[id] = body
				if "query_only" in root and root.query_only:
					body.freeze = true
					body.contact_monitor = false
				root.add_child(body)
			else:
				var view := body.get_child(-1) as MeshInstance3D
				body.remove_child(view)
				body.free()
				bodies[id] = view
				root.add_child(view)
		if not authoritative:
			bodies[id].transform = piece.pose
		elif bodies[id].acceleration != h.gravity:
			bodies[id].set_gravity(h.gravity)


func frames() -> Array:
	_capture()
	return _split(_encode(),"hill")


func _split(data: PackedByteArray, mode: String) -> Array:
	var frames := []
	for i in range(0,data.size(),SLICE):
		frames.append({"mode":mode,"body":"moon" if h.lunar else "earth","revision":h.revision,"start":i,
			"end":i+SLICE >= data.size(),"data":Marshalls.raw_to_base64(data.slice(i,i+SLICE))})
	return frames


func motion() -> Array:
	if bodies.is_empty():
		return []
	_capture()
	var rows := PackedFloat32Array()
	var moving := false
	for id in h.blocks:
		var t: Transform3D = h.blocks[id].pose
		var r := t.basis.get_rotation_quaternion()
		rows.append_array(PackedFloat32Array([t.origin.x,t.origin.y,t.origin.z,r.x,r.y,r.z,r.w]))
		moving = moving or not bodies[id].sleeping
	var data := rows.to_byte_array()
	if data == _last_frame and moving == _active:
		return []
	if _active and (not moving or Time.get_ticks_msec()-_last_save > 1000):
		save_error = not _save()
		_last_save = Time.get_ticks_msec()
	_active = moving
	_last_frame = data
	return _split(data,"hill_motion")


func receive(packet: Dictionary, soil) -> bool:
	if authoritative or int(packet.revision) < h.revision:
		return false
	if packet.start == 0:
		_buffer.clear()
	if packet.start != _buffer.size() or _buffer.size() > LIMIT:
		return false
	_buffer.append_array(Marshalls.base64_to_raw(packet.data))
	if not packet.end:
		return false
	var bytes := _buffer
	_buffer = PackedByteArray()
	if packet.mode == "hill_motion":
		var a := bytes.to_float32_array()
		if packet.revision != h.revision or a.size() != 7*h.blocks.size():
			return false
		var i := 0
		for id in h.blocks:
			var q := Quaternion(a[i+3],a[i+4],a[i+5],a[i+6]).normalized()
			var pose := Transform3D(Basis(q),Vector3(a[i],a[i+1],a[i+2]))
			h.blocks[id].pose = pose
			# The leave handshake may drain motion after the scene is gone.
			if is_instance_valid(bodies.get(id)):
				bodies[id].transform = pose
			i += 7
		return false
	var previous := _copy()
	if not _decode(bytes):
		return false
	_publish(soil,previous)
	return true


func _copy() -> Dictionary:
	var previous := {}
	for key in KEYS:
		var v = h.get(key)
		previous[key] = v.duplicate(true) if v is Dictionary else v
	return previous


func _publish(soil, previous: Dictionary) -> void:
	var dirty := {}
	for name in ["changes","placed","packing","flex","cracks"]:
		var before: Dictionary = previous[name]
		var after: Dictionary = h.get(name)
		for q in before:
			if before[q] != after.get(q):
				h._mark(q,dirty)
		for q in after:
			if not before.has(q):
				h._mark(q,dirty)
	soil.update_hill(h,dirty)
	_sync()


func _commit(soil, previous: Dictionary, actor: String, room: int, text: String) -> bool:
	h.receipt = {"actor":actor,"room":room+1,"notice":text,"revision":h.revision}
	if not _save():
		for key in KEYS:
			h.set(key,previous[key])
		save_error = true
		return false
	_publish(soil,previous)
	_last_frame.clear()
	return true


# Compare the same clearance tests used for walking, before changing
# the saved state or creating/removing any physics bodies.
func _obstructions(soil, players: Array) -> Dictionary:
	soil.field.clear_cache()
	var blocked := {}
	for feet: Vector3 in players:
		if not h.contains(feet):
			continue
		for level in [0.0,0.25,0.58,0.91,1.24,1.57,1.82]:
			var point := feet + Vector3.UP * float(level)
			var gap: float = soil.distance(point)
			if gap < (-0.01 if level in [0.0,1.82] else 0.16):
				blocked[point] = gap
	soil.field.clear_cache()
	return blocked


func reset(soil, scope: String, players := []) -> bool:
	occupied = false
	_capture()
	var previous := _copy()
	if not bodies.is_empty():
		print("[hill] fragments=",bodies.size()," contacts=",contacts," rock_contacts=",pairs)
	if Reset.GRAVITY.has(scope):
		if h.lunar:
			return false
		h.gravity = Reset.GRAVITY[scope]
		h.reload_spans(Hill.SPAWN)
		for b in h.blocks.values():
			if not b.has("room"):
				b.room = h.room(b.pose.origin.x)
		return _commit(soil,previous,"a",-1,"Гравитация пород %.3f м/с²" % h.gravity)
	var before := _obstructions(soil,players)
	var room := int(scope.get_slice(" ",1))-1
	var initial := Hill.new()
	initial.lunar = h.lunar
	initial.gravity = 1.62 if h.lunar else 9.81
	initial.seed()
	for key in ["changes","placed","packing","cracks","flex"]:
		var target: Dictionary = h.get(key)
		for q in target.keys():
			if room < 0 or h.room(q.x*0.25) == room:
				target.erase(q)
		var seed_data: Dictionary = initial.get(key)
		for q in seed_data:
			if room < 0 or h.room(q.x*0.25) == room:
				target[q] = seed_data[q]
	var after := _obstructions(soil,players)
	for point in after:
		if after[point] < before.get(point,INF):
			for key in KEYS:
				h.set(key,previous[key])
			occupied = true
			return false
	for id in h.blocks.keys():
		if room < 0 or h.blocks[id].room == room:
			h.blocks.erase(id)
	for id in h.accounts.keys():
		if room < 0 or id.ends_with("/"+str(room)):
			h.accounts.erase(id)
	if room < 0:
		h.gravity = initial.gravity
	h.revision += 1
	return _commit(soil,previous,"a",room,"Холм восстановлен")


func _rock_hit(eye: Vector3, direction: Vector3, reach: float) -> String:
	if bodies.is_empty():
		return ""
	var ray := PhysicsRayQueryParameters3D.create(eye,eye+direction*reach)
	var hit := root.get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.get("collider") is Rock:
		return hit.collider.key
	return ""


func act(soil, actor: String, row: Dictionary, pitch: float, serial: int, tool: String, players: Array) -> Dictionary:
	var p: Dictionary = row.position
	var feet: Vector3 = soil.map.point(p.x,p.y,p.z)
	var up: Basis = soil.map.basis(p.x,p.z)
	var eye := feet + up.y*1.55
	var direction := up * Basis(Vector3.UP,row.orientation_yaw) * Basis(Vector3.RIGHT,pitch) * Vector3.FORWARD
	if pitch <= -1.03:
		direction = -up.y
	if bodies.is_empty() and not Hill.AREA.grow(h.REACH).has_point(eye):
		return {}
	var hit: Vector3 = soil.trace(eye,direction,h.REACH)
	var rock := _rock_hit(eye,direction,minf(h.REACH,eye.distance_to(hit)))
	if rock.is_empty() and (not hit.is_finite() or not Hill.AREA.has_point(hit)):
		return {}
	var session: String = row.transport_session_id
	var now := Time.get_ticks_msec()
	if serial <= _serial.get(session,0) or now < _next.get(actor,0):
		return {"reject":"Подождите завершения удара"}
	_serial[session] = serial
	var room: int = h.room(hit.x) if rock.is_empty() else h.blocks[rock].room
	var account := actor+"/"+str(room)
	_capture()
	var previous := _copy()
	h.inventory = h.accounts.get(account,{}).duplicate()
	if inventory_graph != null:
		h.inventory = {}
		var balance := Harvest.balance(inventory_graph, actor, Harvest.MINERAL)
		for key in balance:
			h.inventory[Harvest.material(key)] = balance[key]
	var initial := h.inventory.duplicate()
	h.stock = 0
	for units in h.inventory.values():
		h.stock += units
	var result := {}
	var added := PackedVector3Array()
	if not rock.is_empty():
		if tool != "pickaxe" and tool != "shovel":
			return {"reject":"Сначала разберите глыбу"}
		result = h.mine_block(rock)
	else:
		var n := Vector3.ZERO
		for i in 3:
			var delta := Vector3.ZERO
			delta[i] = 0.08
			n[i] = soil.distance(hit+delta) - soil.distance(hit-delta)
		n = n.normalized() if n.length_squared() > 0 else -direction
		match tool:
			"pickaxe": result = h.strike(hit,n,feet)
			"ram": result = h.Ram.apply(h,hit,feet)
			"shovel","fill": result = h.edit(hit,n,feet,tool == "fill",added)
			_: return {}
	if result.has("error"):
		return {"reject":result.error}
	for person in players:
		for point in added:
			if h.near_player(point,person):
				for key in KEYS:
					h.set(key,previous[key])
				return {"reject":"Отойдите от засыпки"}
	for id in h.blocks:
		if not h.blocks[id].has("room"):
			h.blocks[id].room = room
	if inventory_graph == null:
		h.accounts[account] = h.inventory
	else:
		var delta := {}
		for id in M.TYPES:
			delta[Harvest.mineral(id)] = h.inventory.get(id,0) - initial.get(id,0)
		Harvest.stage(outbox, actor, "hill", delta)
	var action := "Засыпка" if tool == "fill" else "Добыто"
	var lines := PackedStringArray()
	for id in result.materials:
		var count: int = result.materials[id]
		lines.append("%s %s  %.3f м³  %.1f кг" % [action,M.TYPES[id].label,count*h.CELL_VOLUME,M.mass_kg(id,count,h.CELL_VOLUME)])
	if result.has("compaction"):
		var c: Dictionary = result.compaction
		lines.append("Уплотнено %.1f кг   •   −%.3f м³" % [c.mass_kg,c.volume_loss_m3])
	var support: Dictionary = result.support
	if support.get("mass_kg",0.0) > 0:
		lines.append("Обвал %.1f кг   •   глыб %d" % [support.mass_kg,support.pieces])
	elif result.has("impact"):
		lines.append("Прогиб %.1f мм   •   повреждение %.0f %%" % [1000*support.deflection,100*support.peak_damage])
	_next[actor] = now + maxi(550,roundi(1000*result.mining.duration_s))
	if not _commit(soil,previous,actor,room,"\n".join(lines)):
		outbox.erase(actor)
		return {"reject":"Ошибка сохранения холма"}
	if hit.is_finite():
		soil.excavated.emit(hit,1.5)
	for b in bodies.values():
		b.sleeping = false
	return h.receipt
