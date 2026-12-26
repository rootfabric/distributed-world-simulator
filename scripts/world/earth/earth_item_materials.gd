extends RefCounted
## Non-grip inventory items use the same dimensions in I2S and in the solver.
const Grips = preload("res://scripts/characters/grip_profiles.gd")
static var SIMPLE := {
	"item/earth/wrench": {"shape":"box", "size":Vector3(.36,.04,.095), "kg":.55, "material":"steel", "color":Color("93adbf")},
	"item/earth/passenger-seat": {"shape":"box", "size":Vector3(.64,.88,.56), "kg":9.0, "material":"steel", "color":Color("33505c")},
	"item/beacon": {"shape":"cylinder", "size":Vector3(0.36,0.42,0.36), "kg":1.2, "material":"aluminum", "color":Color("26c7f2")},
	"item/ore": {"shape":"sphere", "size":Vector3.ONE*0.5, "kg":8.0, "material":"stone", "color":Color("8c6e47")},
	"item/tool/axe": {"shape":"box", "size":Vector3(0.72,0.11,0.32), "kg":1.8, "material":"steel", "color":Color("85512b")},
	"item/tool/mining": {"shape":"box", "size":Vector3(0.72,0.11,0.50), "kg":2.4, "material":"steel", "color":Color("718999")},
	"item/mount-base": {"shape":"box", "size":Vector3(0.42,0.18,0.34), "kg":1.6, "material":"steel", "color":Color("526d78")},
	"item/battery": {"shape":"box", "size":Vector3(0.19,0.25,0.14), "kg":0.6, "material":"aluminum", "color":Color("c58c36")},
}.merged(preload("earth_harvest.gd").recipes()).merged(preload("res://scripts/research/vehicles/earth_modules.gd").recipes())
const STRENGTH := {"aluminum":2, "steel":3, "stone":3, "wood":2, "fabric":1}


static func key(item: Dictionary) -> String:
	var definition: String = item.get("definition_id","")
	return definition if SIMPLE.has(definition) else Grips.kind(item)


static func bounds(kind: String) -> Vector3:
	return SIMPLE[kind].size if SIMPLE.has(kind) else Grips.PROFILES[kind].bounds


static func surface(material: String) -> PhysicsMaterial:
	var result := PhysicsMaterial.new()
	result.friction = 0.78 if material in ["stone","wood"] else 0.64
	result.bounce = 0.03
	return result


static func shape(kind: String) -> Shape3D:
	var recipe: Dictionary = SIMPLE[kind]
	match recipe.shape:
		"sphere":
			var sphere := SphereShape3D.new()
			sphere.radius = recipe.size.x / 2
			return sphere
		"cylinder":
			var cylinder := CylinderShape3D.new()
			cylinder.radius = recipe.size.x / 2
			cylinder.height = recipe.size.y
			return cylinder
	var box := BoxShape3D.new()
	box.size = recipe.size
	return box
