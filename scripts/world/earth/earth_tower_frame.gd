extends Node3D
## A projector owns no rigid bodies. Each complete frame is also a join
## snapshot. Only immutable geometry gets cached, never a scene transform.
const Tower = preload("res://scripts/research/fabric_planet/building_tower.gd")
const Piece = Tower.FragmentPanel
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const LIMIT := 16 * 1024 * 1024
# slide_walls culls at six metres. Half a cell plus the largest rotated
# slab half-diagonal and player margin must fit inside that distance.
const CELLS := 3.0
var material_id: String
var last := {}
var visuals := {}
var _geometry := {}
var _cells := {}


func _init(id: String) -> void:
	material_id = id


func _exit_tree() -> void:
	_clear_cells()


func _clear_cells() -> void:
	for key in _cells:
		Movement.earth_walls.erase(key)
	_cells.clear()


# Movement uses the same solid runs on M3 and on both clients. Index distant
# debris by its own location instead of culling it at the original house.
func _collide(at: Transform3D,shapes: Array) -> void:
	for shape: AABB in shapes:
		var box := at*shape
		if box.position.y>4.0:
			continue
		box.position += position - Vector3(0.25,0,0.25)
		box.size += Vector3(0.5,0,0.5)
		var p := box.get_center()
		# Distinct fractional offsets keep each site's contributions separate.
		var key := Vector2(roundf(p.x/CELLS),roundf(p.z/CELLS))*CELLS
		key.x += position.z*0.001
		if not _cells.has(key):
			_cells[key] = []
			Movement.earth_walls[key] = _cells[key]
		_cells[key].append(box)


# Store visible material state, not the force solver. The main piece uses
# its sparse depth map. Shards reconstruct the cropped map from their spans.
static func _encode(p: Piece) -> Array:
	var s := p.source
	var main := is_same(p.spans,s.boxes)
	return [p.spans,p.frame,p.scale,p.side,p.center,main,s.depth if main else {},
		s.bonds,s.voids,s.offset if s is Tower.Steel else {}]


func _decode(data: Array) -> Piece:
	var s := Tower.Steel.new() if material_id=="steel" else Tower.Slab.new(int(material_id=="stone"))
	s.depth = data[6]
	s.bonds = data[7]
	s.voids = data[8]
	if s is Tower.Steel:
		s.offset = data[9]
	if data[5]:
		s.boxes.assign(data[0])
	var p := Piece.new(s,s.boxes if data[5] else data[0])
	p.frame = data[1]
	p.scale = data[2]
	p.side = data[3]
	p.center = data[4]
	p.compile_piece([],Vector3.ZERO,Color.WHITE,false)
	return p


func _append(rows: Array,keep: Dictionary,key: String,pose: Transform3D,panel: Piece,still: bool) -> void:
	if not _geometry.has(key):
		if panel.trace==null:
			panel.compile_piece([],Vector3.ZERO,Color.WHITE,false)
		_geometry[key] = [_encode(panel),panel.shapes]
	keep[key] = _geometry[key]
	rows.append([key,pose,keep[key][0],still])
	if still:
		_collide(pose,keep[key][1])


func _attached(rows: Array,keep: Dictionary,body: StaticBody3D,parts: Array) -> void:
	var p: Piece = body.get_meta("fold") if body.has_meta("fold") else null
	var key := "a"+str(body.get_instance_id())+"_"+str(p.get_instance_id() if p else 0)
	if p==null and not _geometry.has(key):
		p = Piece.blank(material_id,parts)
	_append(rows,keep,key,body.transform,p,true)


func publish(tower: Tower,site: int,title: String,hits: int) -> Dictionary:
	_clear_cells()
	var rows := []
	var keep := {}
	for wall in tower.walls:
		if not wall.live:
			continue
		var key := "w"+str(wall.get_instance_id())+"_"+str(wall.slab.revision)
		var p := Piece.new(wall.slab,wall.slab.boxes) if not _geometry.has(key) else null
		_append(rows,keep,key,wall.transform,p,true)
	for deck in tower.decks.values():
		_attached(rows,keep,deck,tower._deck_parts())
	for side in tower.ends.values():
		_attached(rows,keep,side.body,side.parts)
	for g in tower.debris.parked+tower.debris.active:
		_append(rows,keep,"p"+str(g.panel.get_instance_id()),g.body.transform,g.panel,not g.body is RigidBody3D)
	_geometry = keep
	var raw := var_to_bytes(rows)
	var blob := Marshalls.raw_to_base64(raw.compress(FileAccess.COMPRESSION_ZSTD))
	var stats := {"site":site,"name":title,"hits":hits,"material":material_id,
		"count":rows.size(),"moving":tower.debris.active.size(),"phase":int(tower.busy()),
		"removed":tower.broken_walls,"lost":tower.deck_losses,"bends":tower.bends,
		"broken_joints":tower.debris.splits,"packed":tower.debris.parked.size(),
		"reactivated":tower.pile.wakes,"digest":blob.sha256_text()}
	last = {"stats":stats,"blob":blob,"size":raw.size()}
	return last


func receive(packet: Dictionary) -> bool:
	var n := int(packet.get("size",0))
	var blob := String(packet.get("blob",""))
	if n<=0 or n>LIMIT or packet.stats.material!=material_id or blob.sha256_text()!=packet.stats.digest:
		return false
	var raw := Marshalls.base64_to_raw(blob).decompress(n,FileAccess.COMPRESSION_ZSTD)
	if raw.size()!=n:
		return false
	var rows = bytes_to_var(raw)
	if not rows is Array or rows.size()!=int(packet.stats.count):
		return false
	var keep := {}
	_clear_cells()
	for row in rows:
		var key: String = row[0]
		if not visuals.has(key):
			var panel := _decode(row[2])
			var node := Node3D.new()
			add_child(node)
			panel.trace.attach(node)
			if panel.lines!=null:
				var cracks := MeshInstance3D.new()
				cracks.transform = panel.trace.transform
				cracks.mesh = panel.lines
				node.add_child(cracks)
			visuals[key] = [node,panel.shapes]
		keep[key] = visuals[key]
		keep[key][0].transform = row[1]
		if row[3]:
			_collide(row[1],keep[key][1])
	for key in visuals:
		if not keep.has(key):
			visuals[key][0].free()
	visuals = keep
	last = packet
	return true
