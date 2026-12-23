extends RefCounted

# The M3 wire format stores a planar triplet. Reserve a disjoint chart well
# beyond the +/- 13,750 km Earth spawn parallel. Never pass it to Earth DEM.
const Chart = preload("chart.gd")
const X := Chart.X
const G := 1.62
# The two test sites face each other along local +Y. Rotate half a turn
# about X to change charts without changing the inertial flight direction.
const SEPARATION := 384400000.
const EARTH_SITE_RADIUS := 6371969.
const MOON_RADIUS := Chart.MOON_RADIUS
const SUN := Vector3(-.55,.64,.47)
const TURN := Basis(Vector3.RIGHT,Vector3.DOWN,Vector3.FORWARD)


static func gap(datum: float) -> float:
	# The landing apron is on the DEM, not on the mean-radius sphere.
	return SEPARATION - EARTH_SITE_RADIUS - datum


static func opposite(pos: Vector3, datum: float) -> Vector3:
	return TURN*pos + Vector3.UP*gap(datum)

const PAD := Vector3(-16,0,-6)


static func contains(x: float) -> bool:
	return absf(x-X) < 6000000.

static func configure(session, soil, parent = null, path := "") -> bool:
	session.h.lunar = true
	soil.map = Chart.new()
	soil.field.lunar_chart = soil.map
	if soil.has_method("open_lunar") and not soil.open_lunar(path):
		return false
	session.h.gravity = G
	return session.setup(soil,parent,path)
