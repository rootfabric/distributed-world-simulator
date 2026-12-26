extends Node3D
## Project the latest confirmed tower state without advancing the solver.
const Tower = preload("res://scripts/research/fabric_planet/building_tower.gd")
const Piece = Tower.FragmentPanel
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Stream = preload("earth_tower_stream.gd")
# slide_walls culls at six metres. Half a cell plus the largest rotated
# slab half-diagonal and player margin must fit inside that distance.
const CELLS := 3.0
var replaced := false
var material_id: String
var stream := Stream.new()
var pending := []
var full := true
var visuals := {}
const Preview = preload("earth_building_preview.gd")
var preview: Preview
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
func set_replaced(value: bool) -> void:
	replaced = value
	visible = not value
	_clear_cells()
	if not replaced:
		for row in stream.rows.values():
			if row[1]:
				_collide(row[0],row[2][1])


func _collide(at: Transform3D,shapes: Array) -> void:
	if replaced:
		return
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


func _append(rows: Dictionary,keep: Dictionary,key: String,pose: Transform3D,panel: Piece,still: bool) -> void:
	if not _geometry.has(key):
		if panel.trace==null:
			panel.compile_piece([],Vector3.ZERO,Color.WHITE,false)
		_geometry[key] = [_encode(panel).duplicate(true),panel.shapes]
	keep[key] = _geometry[key]
	rows[key] = [pose,still,keep[key]]
	if still:
		_collide(pose,keep[key][1])


func _attached(rows: Dictionary,keep: Dictionary,body: StaticBody3D,parts: Array) -> void:
	var p: Piece = body.get_meta("fold") if body.has_meta("fold") else null
	var key := "a"+str(body.get_instance_id())+"_"+str(p.get_instance_id() if p else 0)
	if p==null and not _geometry.has(key):
		p = Piece.blank(material_id,parts)
	_append(rows,keep,key,body.transform,p,true)


func publish(tower: Tower,site: int,title: String,hits: int) -> Dictionary:
	_clear_cells()
	var rows := {}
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
	var stats := {"site":site,"name":title,"hits":hits,"material":material_id,
		"count":rows.size(),"moving":tower.debris.active.size(),"phase":int(tower.busy()),
		"removed":tower.broken_walls,"lost":tower.deck_losses,"bends":tower.bends,
		"broken_joints":tower.debris.splits,"packed":tower.debris.parked.size(),
		"reactivated":tower.pile.wakes}
	var packet := stream.publish(rows,stats,full)
	full = false
	return packet


func receive(packet: Dictionary) -> bool:
	if packet.stats.material!=material_id:
		return false
	if packet.has("preview"):
		if preview==null:
			preview = Preview.new()
			preview.setup(material_id)
			add_child(preview)
		if not preview.draw(packet.preview):
			return false
		_clear_cells()
		pending.clear()
		for pair in visuals.values():
			pair[0].hide()
			pair[0].queue_free()
		visuals.clear()
		stream = Stream.new()
		preview.show()
		return true
	# M3 caches the decoded stream so a late presenter needs no delta replay.
	if packet.get("projection") is Stream:
		stream = packet.projection
	elif not stream.accept(packet):
		return false
	_clear_cells()
	pending.clear()
	for key in visuals.keys():
		if not stream.rows.has(key):
			visuals[key][0].queue_free()
			visuals.erase(key)
	for key in stream.rows:
		var row: Array = stream.rows[key]
		if row[1]:
			_collide(row[0],row[2][1])
		if visuals.has(key):
			visuals[key][0].transform = row[0]
		else:
			pending.append(key)
	_finish_transition()
	return true


func _finish_transition() -> void:
	if preview!=null and preview.visible and pending.is_empty():
		preview.hide()
		for pair in visuals.values():
			pair[0].show()


func build_one() -> void:
	# The key always resolves to the newest pose. A replacement, reset or
	# subsequent fracture drops obsolete work before it can allocate a mesh.
	var key: String = pending.pop_back()
	var row: Array = stream.rows[key]
	var panel := _decode(row[2][0])
	var node := Node3D.new()
	node.visible = preview==null or not preview.visible
	node.transform = row[0]
	add_child(node)
	panel.trace.attach(node)
	if panel.lines!=null:
		var cracks := MeshInstance3D.new()
		cracks.transform = panel.trace.transform
		cracks.mesh = panel.lines
		node.add_child(cracks)
	visuals[key] = [node,panel.shapes]
	_finish_transition()
