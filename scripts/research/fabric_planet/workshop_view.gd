extends "res://scripts/research/fabric_planet/depot_view.gd"

const Parts = preload("res://scripts/research/fabric_planet/workshop_parts.gd")
const WORK := {KEY_6:"pine", KEY_M:"oak", KEY_7:"mount", KEY_8:"push", KEY_9:"pull",
	KEY_0:"lock", KEY_L:"shift"}
const STOPS := {"closed":"Закрыта","open":"Открыта","blocked":"Препятствие","free":"Свободна"}
var target := {}
var attachments := {}


func _overlay() -> void:
	super._overlay()
	var bench := _node(self,ground(Parts.BENCH))
	for x in [-0.85,0.85]:
		for z in [-0.19,0.19]:
			_part(bench,Vector3(x,0.36,z),Vector3(0.1,0.72,0.1),"67432e")
	_part(bench,Vector3(0,0.76,0),Vector3(2.12,0.12,0.6),"bc7950")
	_part(bench,Vector3(0,0.87,0),Vector3(2,0.10,0.20),"dda667")
	_part(bench,Vector3(-0.2,0.92,0),Vector3(0.025,0.012,0.20),TEAL)
	_part(bench,Vector3(-0.8,0.90,0),Vector3(0.06,0.15,0.27),"404957")


func _input(event: InputEvent) -> void:
	super._input(event)
	if not event is InputEventKey or not event.pressed or event.echo or not _pending.is_empty():
		return
	if not WORK.has(event.physical_keycode):
		return
	var spec := {"work":WORK[event.physical_keycode]}
	if spec.work not in ["pine","oak"]:
		if target.is_empty():
			return
		spec.id = target.id
		spec.rev = target.joint.revision
		if spec.work == "mount" and target.joint.wood != "":
			spec.work = "detach"
	_manual = true
	_pending = {"action":"build","spec":spec}


func _queue(removing: bool) -> void:
	super._queue(removing)
	if removing and _pending.get("action") == "remove" and _latest.has(me):
		for row in _latest[me].placed:
			if row.id == _picked and row.has("joint"):
				_pending.spec.socket = row.joint.revision


func _refresh_hud(mine: Dictionary, partner: Dictionary, auto_run: bool) -> void:
	super._refresh_hud(mine, partner, auto_run)
	target = {}
	var distance := Depot.DISTANCE
	for row in mine.placed:
		var d: float = mine.pos.distance_to(row.pos)
		if row.has("joint") and mine.owner != "C" and d <= Depot.DISTANCE and (d <= distance or row.id == _picked):
			target = row
			distance = d
			if row.id == _picked:
				break
	if not focus_row.is_empty() and (target.is_empty() or focus_row.id == _picked):
		return
	ledger.modulate = Color(TEAL)
	if mine.notice != "":
		_notice.text = mine.notice
	_task.text = "Доски  %d  •  %.1f кг" % [mine.bench.pieces, mine.bench.wood_kg]
	_task_tab.reset_size()
	if target.is_empty():
		ledger.text = "ВЕРСТАК     6  сосна    M  дуб      •      4  проём     2  стена     Z  поворот"
		return
	var j: Dictionary = target.joint
	if j.wood == "":
		ledger.text = "%s №%d    7  поставить %s    •    Доски 1,19 м    %d" % [
			"Проём" if target.kind == "door" else "Стена", target.id,
			"створку" if target.kind == "door" else "полку",mine.bench.ready]
		if mine.bench.ready == 0:
			_hotkeys.text = "У верстака   6  пилить сосну    M  пилить дуб    •    B  стройка"
	elif target.kind == "door":
		ledger.text = "ДВЕРЬ №%d    %.1f кг     %.0f°    %s    %s" % [target.id, j.kg,
			rad_to_deg(j.angle), STOPS[j.stop], "СТОПОР" if j.locked else ""]
		_hotkeys.text = "8  толкнуть     9  потянуть     0  стопор     7  снять     B  стройка"
	else:
		ledger.text = "ПОЛКА №%d    %.1f кг   %s   %s" % [target.id, j.kg,
			"Крепёж" if j.fixed else "Опоры", "%.1f / %.1f Н" % [j.left,j.right] if j.stable else "ОТРЫВ"]
		_hotkeys.text = "8  положить    9  взять    L  сдвинуть    0  крепёж    7  снять"


func _leaf(root_node: Node3D, tone: String, locked: bool) -> void:
	for i in 7:
		_part(root_node,Vector3(0.085+0.17*i,1.09,0),Vector3(0.166,2.05,0.06),tone)
	for y in [0.36,1.78]:
		_drum(root_node,Vector3(0,y,0),0.045,0.23,"344452")
		for side in [-1,1]:
			_part(root_node,Vector3(0.59,y,side*0.043),Vector3(1.16,0.12,0.024),"754024")
			_part(root_node,Vector3(0.15,y,side*0.062),Vector3(0.3,0.065,0.018),"344452")
	for side in [-1,1]:
		_part(root_node,Vector3(0.94,1.02,side*0.06),Vector3(0.08,0.22,0.06),"354353")
		_part(root_node,Vector3(0.89,1.05,side*0.115),Vector3(0.17,0.05,0.065),"fb6750" if locked else "ffcd61")


func _shelf(obj: Node3D, j: Dictionary, tone: String) -> void:
	_part(obj,Vector3(0,1.04,0.23),Vector3(1.19,0.07,0.3),tone)
	for x in [-0.5,0.5]:
		_part(obj,Vector3(x,0.94,0.22),Vector3(0.07,0.13,0.26),"394952" if j.fixed else "a77953")
	if j.units:
		_part(obj,Vector3(j.x-0.5,1.17,0.23),Vector3(0.18,0.19,0.19),"8baab6" if j.stable else "ef6256")


func _sync_items(mine: Dictionary, shift: float) -> void:
	super._sync_items(mine, shift)
	var keep := {}
	for row in mine.placed:
		if not row.has("joint") or row.joint.wood == "":
			continue
		var j: Dictionary = row.joint
		var key := "%d/%d" % [row.id,j.revision]
		keep[key] = true
		if not attachments.has(key):
			var obj: Node3D = _built["%d/%s/%d" % [row.id,row.kind,row.plan.turn]]
			var pivot := _node(obj)
			var tone := "d29150" if j.wood == "pine" else "935631"
			if row.kind == "door":
				pivot.position.x = -0.595
				_leaf(pivot,tone,j.locked)
			else:
				_shelf(pivot,j,tone)
			attachments[key] = pivot
		if row.kind == "door":
			attachments[key].rotation.y = -j.angle
	for key in attachments.keys():
		if not keep.has(key):
			if is_instance_valid(attachments[key]):
				attachments[key].queue_free()
			attachments.erase(key)
