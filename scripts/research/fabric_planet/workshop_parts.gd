extends RefCounted

# SI throughout. Gameplay values for two batches, including machining quality.
const STOCK := {"pine":[500.0, 9.0e9, 0.90], "oak":[750.0, 12.0e9, 0.96]}
const KERF := 0.01
const SPAN := 1.0
const BENCH := Vector2(-8.4, -2.3)


static func part(origin: int, serial: int, wood: String, length: float, area: float) -> Dictionary:
	if not STOCK.has(wood) or not is_finite(length) or not is_finite(area) or minf(length, area) <= 0:
		return {}
	var profile: Array = STOCK[wood]
	return {"origin":origin, "serial":serial, "wood":wood, "length":length, "area":area,
		"quality":profile[2], "mass":length * area * profile[0],
		"axial_n_m":profile[1] * profile[2] * area / length}


static func cut(blank: Dictionary, mark: float) -> Array:
	if not is_finite(mark) or mark <= 0 or mark + KERF >= blank.length:
		return []
	var result := []
	for length in [mark, blank.length - mark - KERF, KERF]:
		result.append(part(blank.origin, blank.origin * 3 + result.size(), blank.wood, length, blank.area))
	return result


# Local coordinates measured from the left support. A rigid connection can
# transmit tension. An unfastened shelf loses equilibrium on lift-off.
static func assembly(loads: Array, fixed: bool) -> Dictionary:
	var kg := 0.0
	var moment := 0.0
	for load in loads:
		kg += load.mass
		moment += load.mass * load.x
	var right := 9.81 * moment / SPAN
	var left := 9.81 * kg - right
	var stable := fixed or minf(left, right) >= 0.0
	return {"kg":kg, "com":moment / kg if kg > 0 else 0.0, "stable":stable,
		"left":left if stable else 0.0, "right":right if stable else 0.0}


var stock := {"pine":4, "oak":4}
var roots := {}
var hands := {}
var waste := []


func saw(p: String, wood: String) -> bool:
	if not stock.has(wood) or stock[wood] <= 0:
		return false
	var origin := roots.size() + 1
	var blank := part(origin, -origin, wood, 2.0, 0.02)
	roots[origin] = blank
	stock[wood] -= 1
	var pieces := cut(blank, 0.8)
	waste.append(pieces.pop_back())
	hands[p].append_array(pieces)
	return true


func audit(mounted: Array) -> bool:
	var expected := {}
	var remaining := {"pine":4, "oak":4}
	for root in roots.values():
		remaining[root.wood] -= 1
		var mass := 0.0
		for piece in cut(root, 0.8):
			mass += piece.mass
			expected[piece.serial] = piece
		if not is_equal_approx(root.mass, mass):
			return false
	var actual := mounted + waste
	for hand in hands.values():
		actual.append_array(hand)
	for piece in actual:
		if expected.get(piece.serial) != piece:
			return false
		expected.erase(piece.serial)
	return expected.is_empty() and remaining == stock
