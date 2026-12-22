extends SceneTree

const Site = preload("res://scripts/world/moon_range/site.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Session = preload("res://scripts/world/earth/hill/hill_session.gd")
const Ground = preload("res://scripts/world/earth/earth_terrain_collider.gd")


func _initialize() -> void:
	call_deferred("check_mechanics")


func check_mechanics() -> void:
	var space := SubViewport.new()
	space.own_world_3d = true
	space.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(space)
	var site := Node3D.new()
	space.add_child(site)
	var ground := Ground.new()
	site.add_child(ground)
	ground.setup()
	var soil := Soil.new()
	var rebuild := func(changes): ground.rebuild(changes,soil.tiles)
	soil.rebuilt.connect(rebuild)
	var session := Session.new()
	if not Site.configure(session,soil,site):
		quit(1)
		return
	var row := {"position":{"x":Site.X-16,"y":.005,"z":-14.45},"orientation_yaw":0.,"transport_session_id":"test"}
	var receipt := session.act(soil,"a",row,-.12,1,"shovel",[])
	var count := session.bodies.size()
	print(receipt, " pieces=",count)
	if count < 2:
		quit(1)
		return
	var first := session.motion()
	var mass := 0.
	for b in session.bodies.values():
		if b.acceleration != Site.G:
			quit(1)
			return
		mass += b.mass
	for tick in 145:
		await physics_frame
	var second := session.motion()
	print("mass kg=",mass," contacts=",session.contacts," updated=",second != first)
	var ok := session.contacts > 0 and mass > 1000. and not second.is_empty() and first != second
	var h := session.h
	var pile := Vector3(-40,0,-16)
	var feet := Vector3(-40,0,-14)
	h.stock = 0
	h.inventory.clear()
	var cut := h.edit(pile,Vector3.UP,feet,false)
	var stock := h.stock
	var fill := h.edit(pile,Vector3.UP,feet,true)
	print("extracted=",stock," placed=",fill.get("changed",0)," remaining=",h.stock)
	ok = ok and cut.has("materials") and fill.has("materials") and stock > h.stock and stock-h.stock == fill.get("changed",0)
	soil.rebuilt.disconnect(rebuild)
	space.free()
	print("LUNAR MECHANICS ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
