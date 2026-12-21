extends RefCounted

# SI units in item space. Each contact defines a handle centre, its axis
# toward the index finger and the palm normal toward the material.
const PROFILES := {
	"lamp": {"definition": "item/grip/lamp", "title": "Фонарь", "range": 3.3,
		"bounds": Vector3(0.11, 0.10, 0.29), "carry": Vector3(-0.22, 0.165, 0.43),
		"hands": {"r": [Vector3.ZERO, Vector3.BACK, Vector3.RIGHT, 0.028]}},
	"shovel": {"definition": "item/grip/shovel", "title": "Лопата", "range": 2.7,
		"bounds": Vector3(1.30, 0.08, 0.24), "carry": Vector3(0, -0.125, 0.54),
		"hands": {"r": [Vector3(-0.245, 0, 0), Vector3.LEFT, Vector3.DOWN, 0.019],
			"l": [Vector3(0.225, 0, 0), Vector3.RIGHT, Vector3.DOWN, 0.018]}},
	"crate": {"definition": "item/grip/crate", "title": "Ящик", "range": 1.9,
		"bounds": Vector3(0.58, 0.32, 0.36), "carry": Vector3(0, -0.165, 0.425),
		"hands": {"r": [Vector3(-0.27, 0.05, 0), Vector3.BACK, Vector3.RIGHT, 0.016],
			"l": [Vector3(0.27, 0.05, 0), Vector3.BACK, Vector3.LEFT, 0.016]}},
}
const FLIGHT_MS := 720
const PASS_RANGE := 2.6

static func kind(item: Dictionary) -> String:
	for key in PROFILES:
		if item.get("definition_id") == PROFILES[key].definition:
			return key
	return ""

static func now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)

static func flight_fraction(item: Dictionary) -> float:
	return clampf(float(now_ms() - int(item.get("launch_ms", 0))) / FLIGHT_MS, 0.0, 1.0)
