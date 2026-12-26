extends RefCounted

# Region B (or the single M3) owns the workshop. Player handoffs continue to
# use the same ordered WORKSHOP_STATE stream, never a per-player copy on A.
const Utils = preload("res://scripts/network/contracts/network_contract_utils.gd")
const Model = preload("assembly.gd")
const VERSION := "earth.workshop.v1"
var filename := ""


func open(folder: String, model: Model) -> bool:
	if not folder.is_empty():
		if DirAccess.make_dir_recursive_absolute(folder)!=OK:
			return false
		filename = folder.path_join("workshop-v1.state")
	if filename.is_empty() or not FileAccess.file_exists(filename):
		model.seed_room()
		return save(model)
	var file := FileAccess.open(filename,FileAccess.READ)
	if file==null:
		return false
	var digest := file.get_line()
	var body := file.get_buffer(file.get_length()-file.get_position()).get_string_from_utf8()
	file.close()
	if body.sha256_text()!=digest:
		return false
	var normalized := Utils.canonicalize(JSON.parse_string(body))
	if not normalized.success or not _valid(normalized.value):
		return false
	var state: Dictionary = normalized.value
	model.load_frame(state)
	model.held = state.held
	return true


static func _valid(state) -> bool:
	if not state is Dictionary or state.get("version")!=VERSION:
		return false
	for key in ["rev","serial","grid_serial"]:
		if not state.get(key) is int or state[key]<0:
			return false
	if not state.get("rows") is Array or not state.get("retired") is Array or not state.get("held") is Dictionary:
		return false
	for site in state.retired:
		if not site is int or site>=0:
			return false
	var ids := {}
	var grids := {}
	var settings := {}
	for group in [state.rows]+state.held.values():
		if not group is Array:
			return false
		for row in group:
			if not row is Dictionary or not row.get("grid_owner") is String or not row.get("k") is String:
				return false
			for key in ["id","parent","x","y","z","t","grid_id"]:
				if not row.get(key) is int:
					return false
			if row.t<0 or row.t>=Model.Parts.Geo.POSES.size():
				return false
			if row.id<=0 or row.id>state.serial or ids.has(row.id):
				return false
			if row.grid_id<=0 or row.grid_id>state.grid_serial or grids.get(row.grid_id,row.grid_owner)!=row.grid_owner:
				return false
			if row.k=="section":
				if not row.get("pieces") is Array or row.pieces.is_empty():
					return false
			elif not Model.Parts.LABELS.has(row.k):
				return false
			if row.has("grid_name") and not Model.valid_grid_name(row.grid_name):
				return false
			var pair := [row.get("grid_name",""),row.get("grid_enabled",true)]
			if not pair[1] is bool or settings.get(row.grid_id,pair)!=pair:
				return false
			settings[row.grid_id] = pair
			grids[row.grid_id] = row.grid_owner
			ids[row.id] = row.grid_id
	for row in state.rows:
		if row.parent>0 and ids.get(row.parent)!=row.grid_id:
			return false
	return true


func save(model: Model) -> bool:
	if filename.is_empty():
		return true
	var state := model.snapshot()
	state["version"] = VERSION
	state["held"] = model.held
	var body := JSON.stringify(state)
	var temporary := filename+".tmp"
	var file := FileAccess.open(temporary,FileAccess.WRITE)
	if file==null:
		return false
	file.store_line(body.sha256_text())
	file.store_string(body)
	file.flush()
	var ok := file.get_error()==OK
	file.close()
	return ok and DirAccess.rename_absolute(temporary,filename)==OK
