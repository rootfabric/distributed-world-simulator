extends RefCounted
## Immutable per-world parameters. The same fields drive the camera mesh,
## collision requests, regional brushes and independent vegetation workers.
const DEFAULT := "drain 20260726"
const MODES := ["base", "rock", "drain"]
const LABELS := ["Карта высот", "Скалы", "Скалы и сток"]
const PERIOD := Vector3(19500., 2570., 783.)
# Three scales of exposed rock. The largest blocks survive approach, the
# smallest partings resolve within walking distance. Each uses its own phase.
const JOINT_PERIOD := Vector3(451., 127., 33.)
const JOINT_RISE := Vector3(3.8, 1.04, .22)
const HELP := "surface next | surface <сид> [drain|rock] | surface 0 base"
var key: String
var mode: int
var number: int
var shift: Array[Vector3] = []


static func valid(value: String) -> bool:
	if value.length() > 16:
		return false
	var parts := value.split(" ")
	if parts.size() != 2 or parts[0] not in MODES or not parts[1].is_valid_int():
		return false
	var n := parts[1].to_int()
	return n >= 0 and n <= 2147483647 and str(n) == parts[1] and (parts[0] != "base" or n == 0)


func _init(value: String = DEFAULT) -> void:
	assert(valid(value))
	key = value
	mode = MODES.find(key.get_slice(" ", 0))
	number = key.get_slice(" ", 1).to_int()
	var rng := RandomNumberGenerator.new()
	rng.seed = number
	for i in 3:
		shift.append(Vector3(rng.randf(), rng.randf(), rng.randf()))


func center(n: Vector3, i: int, joints := false) -> Vector3:
	var period := JOINT_PERIOD[i] if joints else PERIOD[i]
	return (n * (6371000. / period) + shift[i]).posmod(1.)


# Outside the high-resolution chart, broad spurs and altitude approximate
# rock exposure. Inside it a flat snowfield stays quiet beside a steep wall.
static func exposure(h: float, regional: float, grade: float, fold: float) -> float:
	var mountain := smoothstep(650., 2350., h)
	var spur := smoothstep(180., 960., h) * smoothstep(.16, 1.12, absf(fold))
	var continental := .035 + .66 * mountain + .28 * spur
	var alpine := .04 + .96 * smoothstep(.12, .62, grade)
	return lerpf(continental, alpine, regional) * smoothstep(12., 80., h)


# Surface-only version of the stream grid's exposed cap. Two intersecting
# joint families interrupt the cap. Keep in sync with terrain.gdshaderinc.
func profile(h: float, regional: float, rolling: float, fold: float, warp: float) -> float:
	var hills := smoothstep(110., 930., h)
	var mountains := smoothstep(900., 2200., h)
	var exposure := smoothstep(.08, .85, hills) * smoothstep(-.45, .65, rolling + .35 * mountains)
	var fault := 1. - smoothstep(.01, .21, absf(fold + .19 * rolling))
	var split := 1. - smoothstep(.01, .18, absf(warp + .065 * fold))
	var rise := exposure * maxf(0., 12. + 3. * fold + warp - 5. * fault - 2. * split)
	var joint := .78 * fold + .16 * warp + .008 * rise - .12 * split - .2 * fault
	var cap := rise * smoothstep(-.32, .42, joint)
	# The 48 m Alps DEM already resolves spurs missing from the global DEM.
	var spurs := (1. - regional) * hills * (1. - .72 * mountains)
	var land := (2. + 29. * hills - 13. * mountains + 82. * spurs) * rolling
	land += (1. + 4. * hills + 14. * spurs) * fold
	if mode == 2:
		var valley := absf(rolling + .24 * fold)
		var spur := absf(fold + .16 * warp)
		var channel := 1. - smoothstep(0., .43, valley)
		var tributary := (1. - smoothstep(0., .31, spur)) * (1. - smoothstep(.24, 1.2, valley))
		land -= (1.3 + 15. * hills + 23. * spurs) * maxf(channel, .55 * tributary)
	return (land + cap) * smoothstep(3., 75., h)


func describe(n: Vector3, height: float, pad: bool) -> Dictionary:
	var biome := "Луга"
	if height <= 0.:
		biome = "Океан"
	elif height < 24.:
		biome = "Побережье"
	elif height > 4870. - 4350. * pow(absf(n.y), 2.3):
		biome = "Снега"
	elif height >= 1800.:
		biome = "Высокогорье"
	elif height >= 480.:
		biome = "Предгорья"
	elif absf(n.y) > .88:
		biome = "Тундра"
	elif absf(n.y) < .26:
		biome = "Тропики"
	var method: String = LABELS[mode]
	if pad:
		method = "Площадка"
	elif height <= 0.:
		method = "Уровень моря"
	elif mode > 0 and height < 240.:
		method = "Холмы и балки" if mode == 2 else "Холмы"
	return {"biome":biome, "method":method, "key":key, "height":height,
		"label":"%s   ·   %s   ·   %s   ·   сид %d" % [biome, method, MODES[mode], number]}
