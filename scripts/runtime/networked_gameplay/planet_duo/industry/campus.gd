extends "res://scripts/runtime/networked_gameplay/planet_duo/frame_tree.gd"

# The long hall has ten adjoining bays per building. All lookup and ownership
# decisions use the same planet-fixed frame on workers, clients and gateway.
const Regions = preload("res://scripts/runtime/networked_gameplay/planet_duo/regions.gd")
const POOL := ["C","D","E","F"]


func _init() -> void:
	var planet := AABB(Vector3(-10,-10,-10),Vector3(3240,60,90))
	add("cosmos","",Transform3D.IDENTITY,planet,"A")
	add("planet","cosmos",Transform3D.IDENTITY,planet,"A")
	add("district","planet",Transform3D.IDENTITY,planet,"A")
	for i in 100:
		var hall := "building/%d" % i
		add(hall,"district",Transform3D(Basis.IDENTITY,Vector3(32*i,0,0)),
			AABB(Vector3(0,-1,-1),Vector3(6,6,42)),"B")
		for j in 10:
			add("room/%d" % (i*10+j),hall,Transform3D(Basis.IDENTITY,Vector3(0,0,j*4)),
				AABB(Vector3(0,-1,0),Vector3(6,6,4)),POOL[(i+j)%POOL.size()])


func locate(pos: Vector2) -> String:
	var building := floori(pos.x/32.0)
	var point := Vector3(pos.x,0,pos.y)
	var hall := "building/%d" % building
	if not nodes.has(hall) or not nodes[hall].bounds.has_point(nodes[hall].inverse * point):
		return "district"
	if pos.y < 0 or pos.y >= 40: return hall
	return "room/%d" % (building*10+floori(pos.y/4.0))


func frame(pos: Vector2, _v: int) -> Dictionary:
	var domain := locate(pos)
	return {"domain":domain,"local_pos":nodes[domain].inverse * Vector3(pos.x,0,pos.y)}


func owner(pos: Vector2, v: int) -> String:
	var domain := locate(pos)
	if v != 1 and domain.begins_with("room/"): return "B"
	return nodes[domain].server


func integrate(pos: Vector2, axis: Vector2, _v: int) -> Vector2:
	return Vector2(pos.x,clampf(pos.y+clampf(axis.y,-1,1)*Regions.STEP*Regions.SPEED,-2,42))
