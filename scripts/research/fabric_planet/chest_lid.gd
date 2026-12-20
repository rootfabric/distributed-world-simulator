extends "res://scripts/research/fabric_planet/hinge.gd"

# Generalized coordinate measured from horizontal, positive when lifting.
const LENGTH := 0.50
const OPEN := PI * 5 / 12
const ACCESS := PI / 3
const HAND_NM := 35.0 * 0.45
const HOLD_SECONDS := 3.0
const RIM := 0.42
const HALF_THICKNESS := 0.03
const BRACKET_BOTTOM := 0.94 - 0.13/2
var item: Dictionary
var mass: float
var hold := 0.0
var auto_support := false


func _init(kit: Dictionary, kg: float) -> void:
	super(Vector2.ZERO,0,{"length":LENGTH,"mass":kg})
	item = kit
	mass = kg
	friction = 0.7


static func ceiling(base_y: float) -> float:
	return asin(clampf((BRACKET_BOTTOM-base_y-RIM-HALF_THICKNESS)/LENGTH,0,1))


func gravity() -> float:
	return -mass * 9.81 * width * 0.5 * cos(angle)


func accessible() -> bool:
	return angle >= ACCESS and stop in ["held","prop"]


func control(action: String) -> bool:
	match action:
		"bolt":
			if angle != 0 or speed != 0 or stop != "closed":
				return false
			locked = not locked
		"raise","open":
			if locked or stop not in ["closed","cargo","falling"]:
				return false
			auto_support = action == "open"
			stop = "lifting"
		"prop":
			if stop == "prop":
				stop = "falling"
			elif stop == "held" and accessible():
				stop = "prop"
			else:
				return false
		"lower":
			if locked or stop not in ["lifting","held","shelf","prop"]:
				return false
			stop = "falling"
		_:
			return false
	return true


func step_lid(dt: float, lower: float, upper: float) -> void:
	if locked or stop in ["closed","prop","cargo"]:
		return
	if stop in ["held","shelf"]:
		hold -= dt
		if hold > 0:
			return
		stop = "falling"
	var lifting := stop == "lifting"
	integrate_speed(gravity() + (HAND_NM * width / LENGTH if lifting else 0.0),dt)
	var next := angle + speed*dt
	# The admissible interval is continuous. Clip the entire swept arc
	# to the first contact, even if one tick spans the whole travel.
	if next >= upper and speed >= 0:
		angle = upper
		# Momentum can still carry a released lid into the upper stop.
		# Only an active hand can then hold it against gravity.
		if lifting:
			stop = "held" if upper == OPEN else "shelf"
			if auto_support and stop == "held":
				control("prop")
			auto_support = false
			hold = HOLD_SECONDS
		else:
			stop = "falling"
		speed = 0
	elif next <= lower and speed <= 0:
		angle = lower
		stop = "closed" if lower == 0 else "cargo"
		speed = 0
	else:
		angle = next
