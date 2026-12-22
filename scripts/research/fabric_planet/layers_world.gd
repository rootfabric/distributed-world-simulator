extends "sheet_world.gd"
## The inspection view shares the rear mesh and has no body of its own.
var stacked: bool
var ids: Array
var preview: Node3D
var replica: MeshInstance3D
var cracks: MeshInstance3D
var received := [0.0,0.0]
var path := ""
var escaped := 0.0
var touched := 0


func _init(combined: bool,choices: Array) -> void:
	stacked = combined
	ids = ["steel","stone"] if stacked else choices.duplicate()


func _ready() -> void:
	add_child(debris)
	for i in 2:
		var panel := Sheet.new(ids[i])
		panel.position = Vector3(0.0 if stacked else 3.2*i,0.25,Plate.D)
		panels.append(panel)
		add_child(panel)
		if not stacked or i==0:
			_rack(panel)
	if stacked:
		panels[1].position.z -= panels[0].thickness
		panels[0].support = panels[1]
		preview = Node3D.new()
		replica = MeshInstance3D.new()
		cracks = MeshInstance3D.new()
		preview.position = Vector3(3.2,0.25,Plate.D)
		add_child(preview)
		preview.add_child(replica)
		preview.add_child(cracks)
		_sync()


func _sync() -> void:
	var stone := panels[1]
	replica.mesh = stone.model.mesh
	replica.material_override = stone.paint
	cracks.mesh = stone.lines.mesh
	cracks.material_override = stone.lines.material_override


func fire(uid: int,at: Vector2,energy: float,spread := 1.0) -> bool:
	if uid<0 or uid>=panels.size() or not at.is_finite():
		return false
	var origin := panels[uid].position+Vector3(at.x,at.y,1)
	var hit := pick(origin,Vector3.FORWARD)
	if not hit:
		return false
	return impact(hit,Vector3.FORWARD,energy,spread)


func impact(hit: Dictionary,ray: Vector3,energy: float,spread: float) -> bool:
	if not is_finite(energy) or energy<=0 or not hit:
		return false
	var start := Time.get_ticks_usec()
	var uid: int = hit.uid
	var at: Vector2 = hit.point
	if stacked:
		received = [0.0,0.0]
		escaped = 0.0
	received[uid] = energy
	path = panels[uid].profile.label
	if stacked and uid==0:
		var steel := panels[0]
		var stone := panels[1]
		var reserve: float = energy*steel.settings.transfer
		received[0] -= reserve
		_damage(0,at,received[0],spread)
		var cut := last_breaks
		var cell := Vector2i(at/Sheet.P).clamp(Vector2i.ZERO,Vector2i(Sheet.NX-1,Sheet.NY-1))
		var through := steel.torn[cell.x+cell.y*Sheet.NX]!=0
		var node := Vector2i((at/Sheet.P).round()).clamp(Vector2i.ZERO,Vector2i(Sheet.NX,Sheet.NY))
		var index := node.x+node.y*Sheet.STRIDE
		var touching := steel.depth[index]+0.00001>=stone.depth[index]
		var direction := ray if through else Vector3.FORWARD
		var point := stone.contact(hit.world-stone.position,direction,INF)
		path = "Сталь удержала удар"
		if (through or touching) and point.is_finite() and reserve>0:
			path = "Пробитие стали" if through else "Передача через контакт"
			received[1] = reserve
			_damage(1,Vector2(point.x,point.y),reserve,spread if through else 1.0)
			last_breaks += cut
			touched += 1
		else:
			# Uncoupled work leaves the two-layer model (void or open gap).
			escaped = reserve
		if steel.pending:
			steel._compile()
	else:
		if stacked:
			path = "В камень через проём"
		_damage(uid,at,energy,spread)
	if stacked:
		_sync()
	shots += 1
	last_panel = uid
	elapsed = Time.get_ticks_usec()-start
	return true
