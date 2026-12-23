extends "res://scripts/world/terrain/procedural_moon_terrain.gd"

# Stable façade for the application layer.
#
# The current implementation is a procedural terrain provider. A future
# NASA DEM or hybrid provider can replace the implementation behind this
# façade without changing players, zones, UI or simulation systems.

const TERRAIN_GENERATOR_VERSION: int = 9


const Climate = preload("res://scripts/world/planetary/surface_climate.gd")


var environment_seconds := 0.0


func update_for_view(view_world_position: Vector3, new_render_origin_world: Vector3,
		spectator_mode: bool, delta: float = 0.0) -> void:
	super.update_for_view(view_world_position, new_render_origin_world, spectator_mode, delta)
	environment_seconds += delta
	var sun := get_node_or_null("ProceduralSun") as DirectionalLight3D
	if sun != null:
		sun.basis = Basis.looking_at(-Climate.sunlight(SUN_DIRECTION, environment_seconds, Climate.MOON_DAY_S))


func get_surface_state(direction: Vector3, seconds := environment_seconds) -> Dictionary:
	return Climate.moon(direction, Climate.sunlight(SUN_DIRECTION, seconds, Climate.MOON_DAY_S))


func get_world_seed() -> int:
	return int(WORLD_SEED)


func get_generator_version() -> int:
	return TERRAIN_GENERATOR_VERSION
