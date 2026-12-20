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
var slots := {} # item ID -> physical place, independent of insertion order
var axle := {}


func free_slot() -> int:
	for i in CAPACITY:
		if not slots.values().has(i):
			return i
	return -1


func insert(item: Dictionary, index: int) -> void:
	cargo.append(item)
	slots[item.id] = index


func extract(index: int) -> Dictionary:
	var item: Dictionary = cargo.pop_at(index)
	slots.erase(item.id)
	return item


func valid_slots() -> bool:
	if slots.size() != cargo.size():
		return false
	var seen := {}
	for item in cargo:
		var index: int = slots.get(item.id,-1)
		if index < 0 or index >= CAPACITY or seen.has(index):
			return false
		seen[index] = true
	return true


func _init(kit: Dictionary) -> void:
	body = kit


func parts() -> Array:
	var result := [body]
	if lid != null:
		result.append(lid.item)
	if not axle.is_empty():
		result.append(axle)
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
			var distance := Lid.LENGTH/2 - slot(slots[cargo[i].id],true).z - HALF_SLOT
			# Signed normal clearance of the top inside corner to the
			# centre plane is d*sin(theta) - height*cos(theta).
			var height := BASE + TALL - Lid.RIM
			var radius := Vector2(distance,height).length()
			lower = maxf(lower,atan2(height,distance) + asin(Lid.HALF_THICKNESS/radius))
	return lower


func load_at_base() -> Dictionary:
	var kg := Physics.item_kg(body)
	var weighted := Vector3(0,Lid.RIM*0.5,0) * kg
	if not axle.is_empty():
		kg += Physics.item_kg(axle)
		weighted += Vector3(0,0,-0.12) * Physics.item_kg(axle)
	if lid != null:
		kg += lid.mass
		weighted += Vector3(0,Lid.RIM + sin(lid.angle)*Lid.LENGTH/2,
			(1.0-cos(lid.angle))*Lid.LENGTH/2) * lid.mass
	for i in cargo.size():
		var mass := Physics.item_kg(cargo[i])
		kg += mass
		weighted += slot(slots[cargo[i].id],cargo[i].kind == "kit") * mass
	return {"kg":kg,"center":weighted/kg}


func report() -> Dictionary:
	var out := load_at_base()
	# Only aggregate geometry is public. No token list or owner inventory.
	var tall := 0
	var occupied := 0
	for i in cargo.size():
		if cargo[i].kind == "kit":
			tall |= 1 << slots[cargo[i].id]
		occupied |= 1 << slots[cargo[i].id]
	out.merge({"id":body.id,"count":cargo.size(),"tall":tall,"mode":"bare","angle":0.0,"speed":0.0})
	if lid != null:
		out.mode = "bolted" if lid.locked else lid.stop
		out.angle = lid.angle
		out.speed = lid.speed
	if not axle.is_empty():
		out.mode = "cart"
	if occupied != (1 << cargo.size()) - 1:
		out.occupied = occupied
	return out
