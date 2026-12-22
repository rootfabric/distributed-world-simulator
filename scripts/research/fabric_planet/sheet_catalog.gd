extends RefCounted
## Data-driven panel library. Each sample receives its own settings.
const PATH := "res://scripts/research/fabric_planet/sheet_materials.json"
static var profiles := {}


static func parse(data: Variant) -> Dictionary:
	if not data is Array:
		return {}
	var result := {}
	for row in data:
		if not row is Dictionary:
			return {}
		for key in ["id","name","response","tint"]:
			if not row.get(key) is String or row[key].strip_edges().is_empty():
				return {}
		if result.has(row.id) or not Color.html_is_valid(row.tint):
			return {}
		if not row.response in ["metal","fiber","glass","stone"]:
			return {}
		for key in ["density","thickness_mm","dent","bend","tear","travel_mm","flex","transfer","seed"]:
			if typeof(row.get(key)) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(row[key]) or row[key]<0:
				return {}
		if row.density<=0 or row.thickness_mm<=0 or row.transfer>1 or row.seed>10000:
			return {}
		if row.dent>=row.bend or row.bend>=row.tear:
			return {}
		if (row.id=="steel" and row.response!="metal") or (row.id=="stone" and row.response!="stone"):
			return {}
		result[row.id] = row.duplicate()
	return result


static func all() -> Dictionary:
	if profiles.is_empty():
		profiles = parse(JSON.parse_string(FileAccess.get_file_as_string(PATH)))
		for key in ["iron","steel","glass","card","stone"]:
			assert(profiles.has(key),"Invalid sheet_materials.json or missing "+key)
	return profiles


static func get_profile(id: String) -> Dictionary:
	return all()[id].duplicate()
