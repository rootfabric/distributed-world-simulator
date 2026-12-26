extends Node3D

# Shared body-fixed elevation sampler. M3 needs the original half-float
# fields but no renderer, texture uploads, mipmaps, lights or geometry.
const RADIUS := 6371000.
const PERIODS := Vector3(41000., 1800., 85.)
const ASSETS := "res://assets/earth_flight/"
# Optional graded site, defined in body-fixed coordinates rather than relative
# to either player's camera. The independent flight scene has no site.
var pad_center := Vector3.ZERO
var pad_height := 0.0
var pad_radii := Vector2.ZERO
const Relief = preload("res://scripts/world/earth/earth_relief.gd")
var relief: Relief
var fields := {}
var alpine := Basis.IDENTITY

static func direction(lat: float, lon: float) -> Vector3:
	var angle := deg_to_rad(lon)
	var phi := deg_to_rad(lat)
	return Vector3(cos(angle)*cos(phi), sin(phi), -sin(angle)*cos(phi))

func _field(key: String, width: int, height: int) -> void:
	var bytes := FileAccess.get_file_as_bytes(ASSETS + key + ".bin").decompress(
		width * height * 2, FileAccess.COMPRESSION_DEFLATE)
	assert(bytes.size() == width*height*2)
	fields[key] = Image.create_from_data(width, height, false, Image.FORMAT_RH, bytes)

func setup_fields() -> void:
	var center := direction(46.55886030311718, 7.91015625)
	var east := Vector3.UP.cross(center).normalized()
	alpine = Basis(east, center, east.cross(center))
	_field("earth",8192,4096)
	_field("alps",1024,1024)
	_field("detail",512,512)
	_field("joints",512,512)

func _sample(img: Image, uv: Vector2) -> float:
	var p := uv * Vector2(img.get_size()) - Vector2.ONE * .5
	var i := floori(p.x)
	var j := floori(p.y)
	var a := i & (img.get_width()-1)
	var b := (i+1) & (img.get_width()-1)
	var c := j & (img.get_height()-1)
	var d := (j+1) & (img.get_height()-1)
	return lerpf(lerpf(img.get_pixel(a,c).r,img.get_pixel(b,c).r,p.x-i),
		lerpf(img.get_pixel(a,d).r,img.get_pixel(b,d).r,p.x-i),p.y-j)

func _uv(n: Vector3) -> Vector2:
	return Vector2(.5+atan2(-n.z,n.x)/TAU, clampf(acos(clampf(n.y,-1.,1.))/PI,.5/4096.,1.-.5/4096.))

func _grade(uv: Vector2) -> float:
	var dx := Vector2(1./1024., 0.)
	var dy := Vector2(0., 1./1024.)
	return Vector2(_sample(fields.alps,uv+dx) - _sample(fields.alps,uv-dx),
		_sample(fields.alps,uv+dy) - _sample(fields.alps,uv-dy)).length() / (98000./1024.)


func _triplanar(img: Image, p: Vector3, w: Vector3) -> float:
	return w.dot(Vector3(_sample(img,Vector2(p.z,p.y)), _sample(img,Vector2(p.x,p.z)),
		_sample(img,Vector2(p.y,p.x))))


# Same height and coastline function as terrain.gdshaderinc, at full resolution.
func get_surface_height(n: Vector3, include_detail := true) -> float:
	var blend := 1.0
	if pad_radii.y > 0.0:
		blend = smoothstep(pad_radii.x, pad_radii.y, (n - pad_center).length() * RADIUS)
		if blend <= 0.0:
			return pad_height
	var h := _sample(fields.earth,_uv(n))
	var coord := (alpine.transposed()*n)*RADIUS
	var uv := Vector2(coord.x,coord.z)/49000.
	var weight := 1.-smoothstep(.36,.495,maxf(absf(uv.x),absf(uv.y))) if coord.y > 0. else 0.
	if weight > 0.:
		h = lerpf(h,_sample(fields.alps,uv+Vector2.ONE*.5),weight)
	if not include_detail:
		return lerpf(pad_height, maxf(0.0, h), blend)
	var w := n*n
	w *= w
	w /= w.x+w.y+w.z
	var heights := Vector3(17.+smoothstep(180.,2400.,h)*110.,3.1,.12)
	heights.x *= 1.-weight
	var terrain_noise := 0.
	for i in range(3):
		var p := n * (RADIUS/PERIODS[i])
		terrain_noise += _triplanar(fields.detail,p,w)*heights[i]
	if relief != null and relief.mode > 0 and h > 3.:
		var layers := Vector3.ZERO
		for i in 3:
			layers[i] = _triplanar(fields.detail,relief.center(n,i),w)
		terrain_noise += relief.profile(h, weight, layers.x, layers.y, layers.z)
		var grade := _grade(uv+Vector2.ONE*.5) if weight > 0. else 0.
		var strength := Relief.exposure(h,weight,grade,layers.y)
		if strength > 0.:
			for i in 3:
				var rock := _triplanar(fields.joints,relief.center(n,i,true),w)
				terrain_noise += strength * Relief.JOINT_RISE[i] * rock
	var ungraded := maxf(0., h + terrain_noise*smoothstep(-15.,60.,h))
	return lerpf(pad_height, ungraded, blend)

func grade_site(center: Vector3, elevation_m: float, radii_m: Vector2) -> void:
	relief = Relief.new()
	pad_center = center.normalized()
	pad_height = elevation_m
	pad_radii = radii_m
