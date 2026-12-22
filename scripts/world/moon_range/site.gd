extends RefCounted

# The M3 wire format stores a planar triplet. Reserve a disjoint chart well
# beyond the +/- 13,750 km Earth spawn parallel. Never pass it to Earth DEM.
const X := 24000000.0
const G := 1.62
# The two test sites face each other along local +Y. Rotate half a turn
# about X to change charts without changing the inertial flight direction.
const SEPARATION := 384400000.
const EARTH_SITE_RADIUS := 6371969.
const MOON_RADIUS := 1737400.
const GAP := SEPARATION - EARTH_SITE_RADIUS - MOON_RADIUS
const TURN := Basis(Vector3.RIGHT,Vector3.DOWN,Vector3.FORWARD)


static func opposite(pos: Vector3) -> Vector3:
	return TURN*pos + Vector3.UP*GAP

const PAD := Vector3(-16,0,-6)
const BOUNDS := Rect2(-62,-42,76,54)

static func contains(x: float) -> bool:
	return absf(x-X) < 100.0

static func local(p: Dictionary) -> Vector3:
	return Vector3(p.x-X,p.y,p.z)

static func configure(session, soil, parent = null, path := "") -> bool:
	session.h.lunar = true
	soil.map = Chart.new()
	session.h.gravity = G
	return session.setup(soil,parent,path)

# Physics operates in the fixed tangent plane of the level test site.
class Chart:
	func point(x: float,y: float,z: float) -> Vector3:
		return Vector3(x-X,y,z)
	func basis(_x: float,_z: float) -> Basis:
		return Basis.IDENTITY
	func inverse(pos: Vector3) -> Vector3:
		return Vector3(X+pos.x,pos.y,pos.z)
