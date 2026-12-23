extends "res://scripts/world/earth/earth_excavation.gd"

const Archive = preload("archive.gd")
const Materials = Field.Materials
var archive := Archive.new()
var buckets := {}
var dirty_hill := {}
var inventory := {}
var geology := Materials.mechanics()
var _next_hit := {}
var _digest := ""


func open_lunar(path: String) -> bool:
	return archive.open(path,_install)


func install_hill(source: Hill) -> void:
	super.install_hill(source)
	_flush_hill()


func update_hill(source: Hill, dirty: Dictionary) -> void:
	super.update_hill(source,dirty)
	checksum = _digest


func _flush_hill() -> void:
	if not dirty_hill.is_empty():
		_rebuild(dirty_hill)
		dirty_hill.clear()
	checksum = _digest


func _install(edit: Array) -> void:
	var point: Vector3 = edit[0]*.001
	var stamp := Vector4(point.x,point.y,point.z,edit[1]*.001)
	inventory[edit[2]] = inventory.get(edit[2],0) + edit[3]
	for key in Field.affected(point):
		if not field.cuts.has(key):
			field.cuts[key] = PackedVector4Array()
		field.cuts[key].append(stamp)
		if Hill.PATCH.has_point(Vector3(key)*2.):
			dirty_hill[key] = true
		else:
			var bucket := Vector3i(key.x>>4,key.y>>4,key.z>>4)
			if not buckets.has(bucket):
				buckets[bucket] = {}
			buckets[bucket][key] = revision+1
	_digest = (_digest + Marshalls.raw_to_base64(var_to_bytes(edit))).sha256_text()
	active_cuts += 1
	revision += 1


func join_frames() -> Array:
	var frames := []
	var start := 0
	for page in archive.pages:
		frames.append({"mode":"lunar_page","start":start,"data":Marshalls.raw_to_base64(page)})
		start += Archive.CAP
	return frames


func receive(packet: Dictionary) -> bool:
	if int(packet.get("start",-1)) != revision:
		return false
	var bytes := Marshalls.base64_to_raw(packet.get("data",""))
	var edits := Archive.decode(bytes,revision)
	if edits.is_empty():
		return false
	for edit in edits:
		_install(edit)
	_flush_hill()
	last = {"body":"moon","revision":revision,"actor":edits[-1][2],"notice":packet.get("notice",""),
		"stock":inventory[edits[-1][2]],"depth_m":packet.get("depth_mm",0)*.001}
	return true


# The same body-fixed sampling lattice determines both credit and debit,
# regardless of mesh LOD, client count or the direction of the brush.
func _measure(center: Vector3, radius: float, fill: bool, players: Array) -> Dictionary:
	var counts := {}
	var lo := Vector3i(((center-Vector3.ONE*radius)*4.).ceil())
	var hi := Vector3i(((center+Vector3.ONE*radius)*4.).floor())
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			for z in range(lo.z,hi.z+1):
				var at := Vector3(x,y,z)*.25
				if at.distance_squared_to(center) >= radius*radius:
					continue
				var natural := field.natural(at)
				var value := field.sample(Vector3i(x,y,z)) if field.on_hill(at) else field.lunar_density(at,natural)
				if (value >= 0.) != fill:
					continue
				if fill:
					for feet: Vector3 in players:
						var up: Vector3 = (feet-map.center).normalized()
						if at.distance_to(feet+up*clampf((at-feet).dot(up),.2,1.6)) < .58:
							return {}
				var id := field.material(maxf(0.,-natural))
				counts[id] = counts.get(id,0)+1
	return counts


func excavate(actor: String, row: Dictionary, pitch: float, serial: int, tool: String, players: Array) -> Dictionary:
	var session: String = row.transport_session_id
	var now := Time.get_ticks_msec()
	if serial <= int(_last_serial.get(session,0)) or now < int(_next_hit.get(actor,0)):
		return {}
	_last_serial[session] = serial
	if tool == "ram":
		return {"reject":"HILL","notice":"Для трамбовки используйте насыпь в пятом зале"}
	var p: Dictionary = row.position
	var basis: Basis = map.basis(p.x,p.z)
	var eye: Vector3 = map.point(p.x,p.y,p.z) + basis.y*1.55
	var aim := basis * Basis(Vector3.UP,row.orientation_yaw) * Basis(Vector3.RIGHT,pitch) * Vector3.FORWARD
	if pitch <= -1.03:
		aim = -basis.y
	var hit := trace(eye,aim,REACH)
	if not hit.is_finite():
		return {"reject":"AIM_DOWN"}
	var fill := tool == "fill"
	var radius := .5 if fill else (.7 if tool == "pickaxe" else 1.)
	var mm := ((hit-aim*(.18 if fill else .36))*1000.).round()
	var point := mm*.001
	var counts := _measure(point,radius,fill,players)
	var total := 0
	var lines := PackedStringArray()
	for id in counts:
		total += counts[id]
		if not fill:
			lines.append("%s   %.3f м³" % [Materials.TYPES[id].label,counts[id]/64.])
	if total == 0:
		return {"reject":"TOO_FAR","notice":"Сместите прицел или отойдите от засыпки"}
	if fill:
		if total > inventory.get(actor,0):
			return {"reject":"HILL","notice":"Сначала добудьте грунт на поверхности Луны"}
		lines.append("Засыпано %.3f м³" % (total/64.))
	var edit := [mm,roundi(radius*(-1000. if fill else 1000.)),actor,-total if fill else total]
	var packet := {"mode":"lunar_cut","start":revision,"notice":"\n".join(lines),
		"depth_mm":roundi(-map.distance(point+aim*radius)*1000.),
		"data":Marshalls.raw_to_base64(Archive.encode(revision,[edit]))}
	if not archive.append(edit):
		return {"reject":"SAVE_FAILED"}
	_install(edit)
	_flush_hill()
	var cost := Materials.excavation(counts,1./64.,geology) if not fill else {}
	_next_hit[actor] = now + maxi(550,roundi(1000.*cost.get("duration_s",0.)))
	return packet
