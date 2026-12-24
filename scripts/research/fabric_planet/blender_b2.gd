extends RefCounted
## Adapter for the seven fixed Lyra panels. Doors keep their double-skin mechanism.
const Lyra = preload("blender_body.gd")
const Sheet = preload("blender_triangle.gd")
const Catalog = preload("sheet_catalog.gd")
const FILE := "res://scripts/research/fabric_planet/blender_b2.json"
static var panels := {}
static var asset_hash := ""


static func weigh(model: RefCounted) -> void:
	Lyra.weigh(model)
	if not panels:
		var data = JSON.parse_string(FileAccess.get_file_as_string(FILE))
		asset_hash = Lyra.asset_hash+"-"+FileAccess.get_sha256(FILE)
		for row in data.parts:
			var points := PackedVector3Array()
			var center := Vector3(row.center[0],row.center[1],row.center[2])
			var p: Dictionary = model.parts[model.ids[row.id]]
			for v in row.vertices:
				points.append(Vector3(v[0],v[1],v[2])+center-p.center)
			var mat := Catalog.get_profile(row.grade)
			panels[row.id] = {"template":{},"points":points,"indices":PackedInt32Array(row.indices),
				"material":mat,"mm":row.mm,"kg":row.measure*row.mm*.001*mat.density}
	for id in model.shells:
		var part: Dictionary = model.parts[id]
		part.kg = panels[part.key].kg+(6.0 if part.key=="roof" else 1.5)


static func shape(skin: Node3D,p: Dictionary) -> Sheet:
	var data: Dictionary = panels[p.key]
	return Sheet.new(skin,data.points,data.indices,data.material,data.mm,Lyra.pieces[p.key].tint,data.template)
