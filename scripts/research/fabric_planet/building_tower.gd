extends "res://scripts/research/fabric_planet/highrise.gd"
const Bearing = preload("building_wall.gd")
const Steel = preload("building_steel.gd")
const PROFILES := {
	"stone":{"name":"Камень","strength":1.20,"stroke":0.0034,"end":"997961","deck":"ad967d","chips":"957966"},
	"concrete":{"name":"Бетон","strength":1.0,"stroke":0.0045,"end":"a7a59e","deck":"8a979a","chips":"ada79d"},
	"steel":{"name":"Сталь","strength":1.60,"stroke":0.025,"end":"577890","deck":"aac8d7","chips":"6e8faa"}
}
var material_id: String
var profile: Dictionary


func _init(floors: int,id: String) -> void:
	super(floors)
	material_id = id
	profile = PROFILES[id]
	fragment_color = Color(profile.chips)
	deck_color = Color(profile.deck)
	end_color = Color(profile.end)
	if id=="steel":
		debris.density = Steel.Catalog.get_profile(id).density*Steel.FILL
	else:
		debris.density = Slab.RHO[int(id=="stone")]


func setup(cache: Dictionary) -> void:
	if not cache.has(material_id):
		cache[material_id] = {}
	super.setup(cache[material_id])


func _bearing(level: int) -> Wall:
	var w := Bearing.new()
	w.strength = (Wall.STRENGTH+(levels-1-level)*250000.0)*profile.strength
	match material_id:
		"steel":
			w.slab = Steel.new()
			w.shader = preload("building_steel.gdshader")
		"stone":
			w.slab = Slab.new(1)
			w.shader = preload("building_stone.gdshader")
	return w


# This range accepts another shot while older fragments are still moving.
# The slab and bearing are updated synchronously. Pending fragments are
# appended to the existing batch and the scheduler retains its clock.
func impact(i: int,p: Vector2,joules: float) -> bool:
	return _strike_wall(i,p,joules)


func _release_wall(i: int,crushed := false) -> void:
	# A torn steel panel drops as a shell, not a grid of crushed blocks.
	super._release_wall(i,crushed and material_id!="steel")


func _stroke() -> float:
	return profile.stroke


# A compound fragment wedged between static shapes may be pushed back
# and forth by penetration correction even with negligible velocity.
func _trapped(g: Dictionary) -> bool:
	var body: RigidBody3D = g.body
	if debris.frames<240 or g.touch<2 or body.linear_velocity.length_squared()>0.09:
		g.trapped = 0
		return false
	if not g.get("trapped",0):
		g.anchor_pose = body.transform
	var origin: Transform3D = g.anchor_pose
	if body.position.distance_to(origin.origin)>0.24 or body.quaternion.angle_to(origin.basis.get_rotation_quaternion())>0.72:
		g.trapped = 0
		return false
	g.trapped += 1
	if g.trapped<120 or body.angular_velocity.length_squared()>0.25:
		return false
	var supports := 0
	for other in body.get_colliding_bodies():
		if other is StaticBody3D:
			supports += 1
	return supports>=2
