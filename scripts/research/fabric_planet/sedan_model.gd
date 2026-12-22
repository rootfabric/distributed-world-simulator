extends "ev_model.gd"
## One connectivity graph. Only the six load paths via the sills carry the roof.
const TRACK := 1.04
const AXLE_X := 2.26
var posts := []
var sills := []
var doors := []
var shells := {}
var lamps := []
var cable := -1
var cargo := -1
var lights := false
var wire_ok := true


func _init(section_only := false) -> void:
	super(true)
	_section()
	if not section_only:
		_complete()
	layers.compile(self,cells)
	compile()
	assert(groups.size()==1,"Disconnected sedan at assembly")


func _section() -> void:
	var floor_id := _piece("core",Vector3(0,0.475,0),Vector3(3.46,0.20,1.86),165,"frame",-1,0)
	battery = _piece("battery",Vector3(0,0.675,0),Vector3(1.32,0.20,1.58),145,"battery",floor_id,1.7)
	storage(battery,PACK_J,PACK_J)
	var roof := _piece("roof",Vector3(0,1.90,0),Vector3(2.58,0.10,2.12),39,"sheet",-1,0)
	shells[roof] = "roof"
	for side: int in [-1,1]:
		var sill := _piece("sill"+str(side),Vector3(0,0.475,side*1.00),Vector3(3.52,0.19,0.18),23,"frame",floor_id,1.4)
		sills.append(sill)
		for i: int in [-1,0,1]:
			var post := _piece("post%d_%d"%[side,i],Vector3(i*1.475,1.2075,side*0.949),
				Vector3(0.56 if i else 0.095,1.315,0.11),8.2,"frame",sill,0.21)
			posts.append(post)
			join_parts(post,roof,Stock.STEEL,0.20)


func release(id: int) -> bool:
	var uid: int = owner[id]
	var before := graph.broken
	for index in graph.adjacent[id]:
		var bond: Dictionary = graph.bonds[index]
		if bond.damage<1:
			bond.damage = 1.0
			graph.broken += 1
	if graph.broken==before:
		return false
	_partition(uid,{"groups":graph.components(groups[uid].ids)},Time.get_ticks_usec())
	return true


func _complete() -> void:
	pass
