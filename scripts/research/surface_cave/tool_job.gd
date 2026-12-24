extends RefCounted
## One private edit at a time. The visible world and its collision remain
## at the previous revision until all affected pieces can be swapped together.
const Field = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
const Builder = preload("res://scripts/research/surface_cave/window_builder.gd")
var source: Field
var field: Field
var hit: Vector3
var normal: Vector3
var feet: Vector3
var fill: bool
var selected: String
var compact: bool
var reload := false
var strike := false
var rockfall := false
var block_id := ""
var added := PackedVector3Array()
var resident: Dictionary
var columns := {}
var pieces := {}
var cavity := {}
var remaining := []
var path: String
var staged := false
var result := {}


func _init(original: Field, states: Dictionary, slot: String, point: Vector3,
		direction: Vector3, position: Vector3, deposit: bool, material_id := "", tamp := false) -> void:
	source = original
	resident = states.duplicate()
	path = slot
	hit = point
	normal = direction
	feet = position
	fill = deposit
	selected = material_id
	compact = tamp


func prepare() -> void:
	field = source.snapshot(true)
	if not field:
		result = {"error": "Не удалось подготовить грунт"}
		return
	if rockfall:
		result = field.rockfall(feet)
	elif reload:
		result = field.reload_spans(feet)
	elif not block_id.is_empty():
		result = field.mine_block(block_id)
	elif strike:
		result = field.strike(hit, normal, feet)
	elif compact:
		result = Field.Ram.apply(field, hit, feet)
	else:
		result = field.edit(hit, normal, feet, fill, added, selected)
	if not result.has("changed"):
		return
	if not safe_to_publish(feet):
		result = {"error": "Отойдите от места осыпания"}
		return
	var airborne: Field
	if result.support.get("mass_kg", 0.0) > 0 and not result.motion.paths.is_empty():
		# Render the opening during flight, excluding grains that have not
		# yet arrived. The authoritative field and collision stay atomic.
		airborne = field.snapshot(true)
		if airborne:
			for track in result.motion.paths:
				var q := Vector3i(((track.points[-1] - Field.ORIGIN) / Field.FINE).round())
				airborne.changes[q] = Field.FINE * 0.5
				airborne.placed.erase(q)
				airborne.packing.erase(q)
	for key in result.tiles:
		# Arithmetic shifts are floor divisions, also for negative coordinates.
		var column := Vector2i(key.x >> 2, key.z >> 2)
		if not resident.get(column, false):
			if not columns.has(column):
				columns[column] = true
				pieces.merge(Builder.build_column(field, column))
				if airborne:
					cavity.merge(Builder.build_column(airborne, column))
		else:
			pieces[key] = Builder.build_block(field, key)
			if airborne:
				cavity[key] = Builder.build_block(airborne, key)
	remaining = pieces.keys()
	if not path.is_empty() and source.blocks.is_empty():
		staged = Field.Store.stage(path, field.noise.seed, field.revision, field.stock, field.changes,
			field.inventory, field.placed, field.packing, field.dynamics())


func safe_to_publish(position: Vector3) -> bool:
	if not reload and (position + Vector3.UP * 1.55).distance_to(hit) > Field.REACH + Field.REACH_EPS:
		return false
	for path in result.motion.paths:
		for point in path.points:
			if Field.near_player(point, position):
				return false
	# The player may have moved into the deposit while it was being built.
	for point in added:
		if Field.near_player(point, position):
			return false
	return true


func discard() -> void:
	if staged:
		DirAccess.remove_absolute(path + ".tmp")
