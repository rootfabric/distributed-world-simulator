extends SceneTree
## Seed one fallen log before the two live servers open the private trial world.
const Logging = preload("res://scripts/world/earth/earth_logging.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].begins_with("earth-pair-") or not args[0].is_valid_filename():
		quit(1)
		return
	var path := ProjectSettings.globalize_path("res://artifacts/" + args[0] + "/excavation")
	if DirAccess.dir_exists_absolute(path):
		quit(1)
		return
	var timber := Logging.new()
	if not timber.open(path):
		timber.free()
		quit(1)
		return
	var map := timber.builder._map
	var z := 24.0 if OS.get_environment("DWS_INV_TIMBER_A") == "1" else -12.4
	var point := map.point(-33.25, 0.18, z)
	var pose := Transform3D(map.basis(-33.25, z) * Basis(Vector3.BACK, PI / 2), point)
	timber._add(pose, 0.8, 30.0, "oak")
	timber.save()
	var ok := FileAccess.file_exists(timber.filename)
	timber.free()
	quit(0 if ok else 1)
