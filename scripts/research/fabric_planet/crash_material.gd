extends RefCounted
## Gameplay calibration in SI units. Thresholds are specific work (J/kg).
enum Kind { UNIFORM, FRAME, SHEET, RIM, ALLOY, TIMBER, GLAZING, MOUNT }
enum Tyre { STANDARD, SOFT, HARD }
const TYRE_NAMES := ["штатная","мягкая","жёсткая"]

var label: String
var dent: float
var bend: float
var tear: float
var compression_limit: float
var compliance: float
var recovery: float
var crush: float
var flex: float


func _init(title: String, start: float, fold: float, detach: float,
		spring: float, decay: float, travel: float, bending: float, limit := 0.12) -> void:
	label = title
	dent = start
	bend = fold
	tear = detach
	compliance = spring
	compression_limit = limit
	recovery = decay
	crush = travel
	flex = bending


static func for_style(style: String) -> Kind:
	match style:
		"frame","keel","axle","leg","pylon": return Kind.FRAME
		"door","hood","roof","flank","bow","aft","fin","spine": return Kind.SHEET
		"wheel": return Kind.RIM
		"fan": return Kind.ALLOY
		"grip","deck","rail","end": return Kind.TIMBER
		"screen","window","glass": return Kind.GLAZING
		"pad","bumper": return Kind.MOUNT
		_: return Kind.UNIFORM


static func profile(kind: Kind):
	match kind:
		Kind.FRAME: return new("Силовая сталь",32,92,196,0.0016,34,0.28,0.46,0.035)
		Kind.SHEET: return new("Листовая обшивка",4,30,90,0.0034,25,1.10,1.0)
		Kind.RIM: return new("Диск",11,50,114,0.002,28,0.42,0.56)
		Kind.ALLOY: return new("Сплав турбины",12,48,125,0.0026,29,0.62,0.74,0.07)
		Kind.TIMBER: return new("Дерево",9,41,99,0.0034,24,0.59,0.78)
		Kind.GLAZING: return new("Фонарь",13,47,96,0.002,32,0.35,0.76,0.04)
		Kind.MOUNT: return new("Демпфер",8,45,112,0.006,18,0.86,0.87)
		_: return new("Единый материал",7,43,103,0.004,23,1.0,1.0)


## Same envelope and mass across tyres. Speed at bottoming out depends on stroke.
static func tyre(mode: Tyre) -> Dictionary:
	match mode:
		Tyre.SOFT: return {"compliance":0.011,"stroke":0.92,"recovery":15.0}
		Tyre.HARD: return {"compliance":0.005,"stroke":0.47,"recovery":26.0}
		_: return {"compliance":0.008,"stroke":0.76,"recovery":19.0}
