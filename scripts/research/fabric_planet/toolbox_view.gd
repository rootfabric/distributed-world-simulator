extends "res://scripts/research/fabric_planet/chest_view.gd"

const Box = preload("res://scripts/research/fabric_planet/toolbox.gd")
const FitMenu = preload("res://scripts/research/fabric_planet/toolbox_menu.gd")


func _new_menu() -> Menu:
	return FitMenu.new()


func _tool(parent: Node3D, at: Vector3, kind: String) -> void:
	var head := at+Vector3.RIGHT*0.048
	if kind == "hammer":
		_part(parent,at,Vector3(0.135,0.024,0.019),"f7af58")
		_part(parent,head,Vector3(0.036,0.04,0.064),"bdd5dd")
	else:
		_part(parent,at,Vector3(0.116,0.018,0.026),"91b7d5")
		for k in [-1,1]:
			_part(parent,head+Vector3(0.007,0,k*0.019),Vector3(0.036,0.02,0.014),"d2ebff")
		_drum(parent,at-Vector3.RIGHT*0.046,0.021,0.024,"d2ebff")


func _mounted(obj: Node3D, dim: Vector3i, shape: Array) -> void:
	var kind: String = shape[1]
	var anchor := Box.point(dim,shape[0],Box.footprint(kind,shape[2]))
	# Grid X points right as seen from the latch side.
	anchor.x = -anchor.x
	var part := _node(obj,anchor)
	part.rotation.y = -PI/2 if shape[2] else 0.0
	if kind == "scrap":
		_part(part,Vector3.UP*0.03,Vector3(0.066,0.06,0.064),"de8b44")
	elif kind in Box.TOOLS:
		_tool(part,Vector3.UP*0.022,kind)
	else:
		var tray := kind == "tray"
		var w := 0.23 if tray else 0.152
		var depth := 0.148 if tray else 0.07
		_part(part,Vector3.UP*0.018,Vector3(w,0.036,depth),"15786f")
		for k in [-1,1]:
			_part(part,Vector3(k*(w/2-0.006),0.04,0),Vector3(0.009,0.04,depth),"57cbb1")
		for i in shape[3].size():
			var position_local := Box.clip_position(kind,i,false)
			if shape[3][i] != "":
				_tool(part,position_local,shape[3][i])
			_part(part,position_local-Vector3.RIGHT*0.018,Vector3(0.012,0.048,0.043),BRASS)


func _model(parent: Node3D, c: Dictionary) -> Node3D:
	if not c.has("rig"):
		return super._model(parent,c)
	var rig: Dictionary = c.rig
	var dim: Vector3i = rig.dims
	var w := 0.01*(dim.x+8)
	var d := 0.01*(dim.y+8)
	var h := 0.01*(dim.z+8)
	var obj := _node(parent)
	var shell := _node(obj,Vector3.UP*w*0.5*sin(Box.ANGLE)*absf(rig.lean))
	shell.rotation.z = rig.lean*Box.ANGLE
	_part(shell,Vector3.UP*0.025,Vector3(w,0.05,d),"344957")
	for k in [-1,1]:
		_part(shell,Vector3(k*(w/2-0.02),h/2,0),Vector3(0.04,h-0.04,d),CHEST_WOOD)
		_part(shell,Vector3(0,h/2,k*(d/2-0.02)),Vector3(w-0.08,h-0.04,0.04),"c08147")
		for side in [-1,1]:
			_part(shell,Vector3(side*(w/2-0.016),h/2,k*(d/2-0.016)),Vector3(0.04,h,0.04),IRON)
	if rig.line:
		var x: float = (rig.line-Box.grid(dim).x*0.5)*Box.PITCH
		_part(shell,Vector3(-x,Box.BASE+0.0045*dim.z,0),Vector3(0.008,dim.z*0.009,dim.y*0.01),BRASS)
	for shape in rig.shapes:
		_mounted(shell,dim,shape)
	var axis := _node(shell,Vector3(0,h,d/2))
	axis.name = "Pivot"
	obj.set_meta("axis",axis)
	if c.mode != "bare":
		_part(axis,Vector3(0,0,-d/2),Vector3(w,0.06,d),"bc713b")
		for k in [-1,1]:
			_part(axis,Vector3(k*w*0.35,0.035,-d/2),Vector3(0.036,0.012,d),IRON)
		_part(axis,Vector3(0,-0.036,-d),Vector3(0.07,0.10,0.02),BRASS)
	if c.mode == "bolted":
		_part(shell,Vector3(0,h-0.065,-d/2-0.022),Vector3(0.16,0.04,0.02),IRON)
	if c.mode == "prop":
		var a := Vector3(w/2,h*0.42,-d*0.36)
		var b := Vector3(w/2,h+sin(c.angle)*d*0.8,d/2-cos(c.angle)*d*0.8)
		var brace := _part(shell,(a+b)/2,Vector3(0.019,a.distance_to(b),0.019),BRASS)
		brace.rotation.x = atan2(b.z-a.z,b.y-a.y)
	return obj


func present(states: Dictionary, delta: float, auto_run: bool) -> void:
	super.present(states,delta,auto_run)
	if menu.visible:
		_status.text = "Монтаж"
	if first_person or building or not (showcase or inspect_chest) or not selected_stand.has("chest"):
		return
	var key := "%d/%d" % [selected_stand.id,selected_stand.depot.revision]
	if models.has(key):
		var obj: Node3D = models[key]
		var focus := obj.global_position+Vector3.UP*0.23+obj.global_basis.z*0.045
		camera.fov = 21
		camera.position = focus + obj.global_basis*Vector3(0.0,2.9,-0.57)
		camera.look_at(focus)


func _refresh_hud(mine: Dictionary, partner: Dictionary, auto_run: bool) -> void:
	super._refresh_hud(mine,partner,auto_run)
	if selected_stand.has("chest"):
		var c: Dictionary = selected_stand.chest
		ledger.text = "ЯЩИК №%d    %.0f кг     %s    ·    %.0f°    ·    Наклон %d°" % [
			c.id,c.kg,STATES[c.mode],rad_to_deg(c.angle),c.rig.lean*25]
		_hotkeys.text = "E   монтаж    Tab   крупный план     I   перенос     B   стройка"
