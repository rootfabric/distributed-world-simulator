extends "breach_world.gd"
const Sheet = preload("sheet_panel.gd")
const Frame = preload("mono_walker.gd")
var panels: Array[Sheet] = []
var last_panel := 0
var batching := false
var frame_hits := 0
var frame_bakes := 0
var frame_tiles := 0
var frame_us := 0
var _start_hits := 0
var _start_bakes := 0
var _start_tiles := 0


func begin_step(multiple: bool) -> void:
	batching = multiple
	_start_hits = shots
	_start_bakes = panels[0].bakes+panels[1].bakes
	_start_tiles = panels[0].rebuilt+panels[1].rebuilt
	for panel in panels:
		panel.batching = multiple


func end_step(start: int) -> void:
	if batching:
		for panel in panels:
			panel.flush()
		batching = false
	if shots!=_start_hits:
		frame_hits = shots-_start_hits
		frame_bakes = panels[0].bakes+panels[1].bakes-_start_bakes
		frame_tiles = panels[0].rebuilt+panels[1].rebuilt-_start_tiles
		frame_us = Time.get_ticks_usec()-start


func _ready() -> void:
	add_child(debris)
	for i in 2:
		var panel := Sheet.new(i==1)
		panel.position = Vector3(3.2*i,0.25,Plate.D)
		panels.append(panel)
		add_child(panel)
		_rack(panel)


func _rack(panel: Sheet) -> void:
	var accent := "78d6dc" if panel.steel else "ffb86a"
	for x in [0.0,Sheet.W]:
		Frame._block(panel,Vector3(x,1.12,-0.035),Vector3(0.09,2.72,0.12),"1a262e")
		Frame._block(panel,Vector3(x,-0.21,0),Vector3(0.25,0.08,0.70),"26343f")
	for y in [0.0,Sheet.H]:
		Frame._block(panel,Vector3(1.4,y,0),Vector3(2.91,0.092,0.10),"222e37")
		Frame._block(panel,Vector3(1.4,y,0.052),Vector3(2.64,0.014,0.005),accent)
	for side in 2:
		for i in 9:
			var bolt := MeshInstance3D.new()
			var head := CylinderMesh.new()
			head.radial_segments = 6
			head.top_radius = 0.021
			head.bottom_radius = 0.023
			head.height = 0.016
			bolt.mesh = head
			bolt.rotation.x = PI/2
			bolt.position = Vector3(Sheet.W*side,0.30*i,0.06)
			panel.add_child(bolt)


func pick(origin: Vector3,ray: Vector3,reach := INF) -> Dictionary:
	var hit := {}
	for i in panels.size():
		var sheet := panels[i]
		var point := sheet.contact(origin-sheet.position,ray,reach)
		if point.is_finite():
			var pos := sheet.position+point
			reach = pos.distance_to(origin)
			hit = {"uid":i,"point":Vector2(point.x,point.y),"world":pos}
	return hit


func total() -> float:
	return panels[0].mass()+panels[1].mass()


func fire(uid: int,at: Vector2,energy: float,spread := 1.0) -> bool:
	if uid<0 or uid>=panels.size() or not at.is_finite() or not is_finite(energy) or energy<=0:
		return false
	if at.x<0 or at.y<0 or at.x>Sheet.W or at.y>Sheet.H:
		return false
	var start := Time.get_ticks_usec()
	_damage(uid,at,energy,spread)
	shots += 1
	last_panel = uid
	elapsed = Time.get_ticks_usec()-start
	return true


func _damage(uid: int,at: Vector2,energy: float,spread: float) -> void:
	var panel := panels[uid]
	var before := panel.lost
	var kg := panel.mass()
	panel.strike(at,energy,spread<1,panel.support!=null)
	last_breaks = panel.lost-before
	var removed := kg-panel.mass()
	if removed>0 and removed/panel.density<0.00006:
		dust += removed
	elif removed>0:
		# One equivalent folded scrap per tear, with the actual removed mass.
		debris.density = panel.density
		var volume := removed/panel.density
		var length := minf(0.52,sqrt(volume/0.05))
		var size := Vector3(length,length,volume/(length*length))
		var center := panel.position+Vector3(at.x,at.y,-panel.peak-0.14-size.z*0.5)
		var kick := Vector3(0,-1,-2)
		if panel.support:
			center.z = panel.position.z+0.14+size.z*0.5
			kick.z = 2
		debris.launch([AABB(-size*0.5,size)],Transform3D(Basis.IDENTITY,center),kick,Color(panel.settings.tint))


func overlay(on: bool) -> void:
	debug = on
	for sheet in panels:
		sheet.paint.set_shader_parameter("heat",on)
