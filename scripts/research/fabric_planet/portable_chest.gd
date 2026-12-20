extends RefCounted

const Lid = preload("res://scripts/research/fabric_planet/chest_lid.gd")
const Physics = preload("res://scripts/research/fabric_planet/depot_model.gd")
const CAPACITY := 4
const BASE := 0.05
const TALL := 0.45
const SHORT := 0.18
const HALF_SLOT := 0.055
var body: Dictionary
var lid: Lid
var cargo := []


func _init(kit: Dictionary) -> void:
	body = kit


func parts() -> Array:
	var result := [body]
	if lid != null:
		result.append(lid.item)
	return result + cargo


func accessible() -> bool:
	return lid == null or lid.accessible()


static func slot(index: int, tall: bool) -> Vector3:
	# Local coordinates relative to base, hinge on the positive Z edge.
	return Vector3(-0.145 if index%2 == 0 else 0.145,
		BASE + (TALL if tall else SHORT)*0.5, 0.11 if index < 2 else -0.11)


func lower_stop() -> float:
	var lower := 0.0
	for i in cargo.size():
		if cargo[i].kind == "kit":
			var distance := Lid.LENGTH/2 - slot(i,true).z - HALF_SLOT
			# Signed normal clearance of the top inside corner to the
			# centre plane is d*sin(theta) - height*cos(theta).
			var height := BASE + TALL - Lid.RIM
			var radius := Vector2(distance,height).length()
			lower = maxf(lower,atan2(height,distance) + asin(Lid.HALF_THICKNESS/radius))
	return lower


func load_at_base() -> Dictionary:
	var kg := Physics.item_kg(body)
	var weighted := Vector3(0,Lid.RIM*0.5,0) * kg
	if lid != null:
		kg += lid.mass
		weighted += Vector3(0,Lid.RIM + sin(lid.angle)*Lid.LENGTH/2,
			(1.0-cos(lid.angle))*Lid.LENGTH/2) * lid.mass
	for i in cargo.size():
		var mass := Physics.item_kg(cargo[i])
		kg += mass
		weighted += slot(i,cargo[i].kind == "kit") * mass
	return {"kg":kg,"center":weighted/kg}


func report() -> Dictionary:
	var out := load_at_base()
	# Only aggregate geometry is public. No token list or owner inventory.
	var tall := 0
	for i in cargo.size():
		if cargo[i].kind == "kit":
			tall |= 1 << i
	out.merge({"id":body.id,"count":cargo.size(),"tall":tall,"mode":"bare","angle":0.0,"speed":0.0})
	if lid != null:
		out.mode = "bolted" if lid.locked else lid.stop
		out.angle = lid.angle
		out.speed = lid.speed
	return out
