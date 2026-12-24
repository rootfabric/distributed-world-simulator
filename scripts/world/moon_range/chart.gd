extends RefCounted
## The chart origin is the hill apron. All edits are body-fixed Cartesian
## metres. Only player rows and console destinations use geographical angles.
const Climate = preload("res://scripts/world/planetary/surface_climate.gd")
const SUN := Vector3(-.55,.64,.47)
const SITE := Basis(Vector3.FORWARD,Vector3.RIGHT,Vector3.DOWN)
const MOON_RADIUS := 1737400.
const X := 24000000.
const RELIEF := "res://assets/lunar_flight/relief.bin"
const SIDE := 1024
const PERIODS := Vector4(412000.0, 18600.0, 740.0, 29.0)
const HEIGHTS := Vector4(16200.0, 1010.0, 38.0, 1.05)
var samples := PackedFloat32Array()
var walking_band := PackedFloat32Array()
var center: Vector3
var datum: float
var image: Image


func _init() -> void:
	var raw := FileAccess.get_file_as_bytes(RELIEF)
	assert(raw.size() == SIDE * SIDE * 2)
	var data := Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_RH, raw)
	data.convert(Image.FORMAT_RF)
	samples = data.get_data().to_float32_array()
	data.generate_mipmaps()
	# Keep head height independent of centimetre-scale ripple and changing LOD.
	walking_band = data.get_data().slice(data.get_mipmap_offset(2),data.get_mipmap_offset(3)).to_float32_array()
	image = data
	datum = MOON_RADIUS + get_surface_height(SITE.y)
	center = Vector3.DOWN * datum


static func sunlight(seconds: float) -> Vector3:
	return Climate.sunlight(SITE * SUN, seconds, Climate.MOON_DAY_S)


func get_surface_state(direction: Vector3, seconds := 0.0) -> Dictionary:
	return Climate.moon(direction, sunlight(seconds))


func _sample(uv: Vector2, fine: bool) -> float:
	var side := (SIDE >> 2) if fine else SIDE
	var heights := walking_band if fine else samples
	var p := uv * side - Vector2.ONE * 0.5
	var x := floori(p.x)
	var y := floori(p.y)
	var a := x & (side-1)
	var b := (x+1) & (side-1)
	var c := (y & (side-1)) * side
	var d := ((y+1) & (side-1)) * side
	return lerpf(lerpf(heights[c+a], heights[c+b], p.x-x),
		lerpf(heights[d+a], heights[d+b], p.x-x), p.y-y)

# Same triplanar lookup as surface.gdshaderinc, including half-texel offsets.
func get_surface_height(direction_value: Vector3) -> float:
	var n := direction_value.normalized()
	var w := n * n
	w = w*w*w
	w /= w.x + w.y + w.z
	var result := 0.0
	for i in range(4):
		var p := n * (MOON_RADIUS / PERIODS[i])
		var v := Vector3(_sample(Vector2(p.z,p.y),i==3), _sample(Vector2(p.x,p.z),i==3), _sample(Vector2(p.y,p.x),i==3))
		result += w.dot(v) * HEIGHTS[i]
	return result

func level(up: Vector3) -> float:
	# Grade the same 77 m landing site as the clipmap. The origin is on
	# +X in the Moon-fixed basis, not on the opposite meridian.
	var blend := smoothstep(77.,155.,Vector2(up.x,up.z).length()*datum) if up.y > .99 else 1.
	if blend == 0.:
		return datum/up.y
	var natural := MOON_RADIUS + get_surface_height(SITE*up)
	return natural if blend == 1. else lerpf(datum/up.y,natural,blend)


func distance(p: Vector3) -> float:
	var radial := p-center
	if radial.y > 0. and Vector2(p.x,p.z).length_squared() < 76.*76.:
		return p.y
	if radial.length_squared() < 1.:
		return -datum
	return radial.length()-level(radial.normalized())


func basis(x: float, z: float) -> Basis:
	var lon := (x-X)/datum
	var lat := -z/datum
	var up := Vector3(sin(lon)*cos(lat),cos(lon)*cos(lat),-sin(lat))
	var east := Vector3(cos(lon),-sin(lon),0.)
	return Basis(east,up,east.cross(up))


func point(x: float,y: float,z: float) -> Vector3:
	var up := basis(x,z).y
	return center + up*(level(up)+y)


func inverse(pos: Vector3) -> Vector3:
	var up := (pos-center).normalized()
	var lon := atan2(up.x,up.y)
	var lat := atan2(-up.z,Vector2(up.x,up.y).length())
	return Vector3(X+lon*datum,distance(pos),-lat*datum)


# A point beyond either pole also has a reflected representation. Keep the
# tangent axes closest to the previous stride instead of flipping the camera.
func inverse_step(pos: Vector3, previous: Basis) -> Vector3:
	var result := inverse(pos)
	if basis(result.x,result.z).x.dot(previous.x) < 0.:
		result.x += PI*datum if result.x < X else -PI*datum
		result.z = (PI*datum if result.z >= 0. else -PI*datum) - result.z
	return result


func geographic(lat: float,lon: float,height: float) -> Transform3D:
	var x := X+datum*deg_to_rad(lon)
	var z := -datum*deg_to_rad(lat)
	return Transform3D(basis(x,z),point(x,height,z))
