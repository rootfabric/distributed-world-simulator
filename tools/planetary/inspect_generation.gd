extends SceneTree
## Headless, read-only query. Longitude is positive toward -Z.
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")


func _initialize() -> void:
	quit(1)
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or not args[1].is_valid_float() or not args[2].is_valid_float():
		push_error("Expected body_id latitude_deg longitude_deg")
		return
	var lat := args[1].to_float()
	var lon := args[2].to_float()
	if not is_finite(lat) or not is_finite(lon) or absf(lat) > 90 or absf(lon) > 180:
		push_error("Invalid coordinates")
		return
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var p: Dictionary = profiles.get(args[0], {})
	var generator := Layers.create(p)
	if generator == null:
		push_error("Invalid profile")
		return
	var up := Layers.Generator.direction(lat, lon)
	var cell := Layers.Generator.address(up, int(p.cave_level))
	var point := generator.sample(up)
	var region := generator.generate_cell(cell, int(p.cave_level))
	if point.is_empty() or region.is_empty():
		return
	print(JSON.stringify({"point": point.layers, "cell_id": region.cell_id,
		"cell_center": [region.up.x, region.up.y, region.up.z], "cell_layers": region.layers}))
	quit(0)
