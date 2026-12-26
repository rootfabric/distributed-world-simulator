extends Node
## Client presentation only. Godot culls geometry from the current camera,
## independently of gameplay visibility, replication and the floating origin.
const DEFAULT_M := 1000
const MIN_M := 100
const MAX_M := 3000
const USAGE := "render.distance [100..3000|reset]"
signal distance_changed(meters: int)

var meters := DEFAULT_M
var _excluded: Array
var _world: Node


static func object_range(base: int, size_m: float) -> float:
	# A two-metre object uses the nominal distance.
	return base * clampf(sqrt(size_m / 2.0), 0.35, 2.0)


static func tree_range(base: int, height: float) -> float:
	return base * (3.0 + height / 8.0)


func bind(world: Node, excluded: Array) -> void:
	_world = world
	_excluded = excluded
	get_tree().node_added.connect(_added)
	_refresh(world)


func _skip(node: Node) -> bool:
	return node in _excluded or node is Camera3D or node is CanvasLayer or node is SubViewport \
		or node.is_in_group(&"earth_admin_overlays")


func _refresh(node: Node) -> void:
	if _skip(node):
		return
	if node is GeometryInstance3D:
		_apply(node)
	for child in node.get_children():
		_refresh(child)


func _added(node: Node) -> void:
	if not node is GeometryInstance3D:
		return
	# The mesh, transform and ancestors may only be ready after add_child().
	if node.get_parent() not in _excluded:
		_apply_new.call_deferred(node)


# A streamed mesh may already be freed when the deferred call runs.
func _apply_new(node: Variant) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return
	var parent: Node = node
	while parent != _world:
		if parent == null or _skip(parent):
			return
		parent = parent.get_parent()
	_apply(node)


func _apply(node: GeometryInstance3D) -> void:
	if node is Label3D:
		return # UI hints have their own legibility limits.
	var extent := node.get_aabb().size * node.global_basis.get_scale().abs()
	var limit := object_range(meters, extent[extent.max_axis_index()])
	if node.has_meta("planet_range"):
		limit = minf(limit, node.get_meta("planet_range"))
	node.visibility_range_end = limit
	node.visibility_range_end_margin = limit * 0.04


func command(args: Array[String]) -> Dictionary:
	var requested := meters
	if args.size() == 1 and args[0] == "reset":
		requested = DEFAULT_M
	elif args.size() == 1 and args[0].is_valid_int():
		requested = args[0].to_int()
	elif not args.is_empty():
		return {"success":false, "error_code":"INVALID_DISTANCE", "output":USAGE}
	if requested < MIN_M or requested > MAX_M:
		return {"success":false, "error_code":"INVALID_DISTANCE", "output":USAGE}
	if meters != requested:
		meters = requested
		_refresh(_world)
		distance_changed.emit(meters)
	var low := roundi(tree_range(meters, 6))
	var high := roundi(tree_range(meters, 13))
	return {"success":true, "details":{"meters":meters, "tree_min_m":low, "tree_max_m":high},
		"output":"Дальность %d м для объекта 2 м, деревья %d–%d м по высоте. %s" % [meters, low, high, USAGE]}
