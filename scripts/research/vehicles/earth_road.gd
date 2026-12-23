extends RefCounted
## Records use metres on the spawn parallel. Drive distances and impulses are
## in the tangent plane of the chassis, even across the longitude cut.
const Map = preload("res://scripts/world/earth/earth_voxel_map.gd")
# Aim the solo lane between the solid posts at X = -8 and -4.
const SOLO_X := -6.0


static func frame(s: Dictionary) -> Basis:
	var lon: float = Map.LON+s.x/Map.PARALLEL
	var east := Vector3(-sin(lon),0,-cos(lon))
	var up := Map.direction(s.x,s.z)
	return Basis(east,up,east.cross(up))


static func set_up(s: Dictionary,up: Vector3) -> void:
	s.x = wrapf(atan2(-up.z,up.x)-Map.LON,-PI,PI)*Map.PARALLEL
	s.z = (Map.LAT-atan2(up.y,Vector2(up.x,up.z).length()))*Map.SEA_R


static func move(s: Dictionary,delta: Vector2) -> void:
	if delta.is_zero_approx():
		return
	var old := frame(s)
	var tangent := old.x*delta.x+old.z*delta.y
	var forward := old.x*cos(s.h)-old.z*sin(s.h)
	var rotation := Basis(old.y.cross(tangent).normalized(),delta.length()/Map.SEA_R)
	set_up(s,rotation*old.y)
	forward = rotation*forward
	var here := frame(s)
	s.h = atan2(-forward.dot(here.z),forward.dot(here.x))


static func offset(a: Dictionary,b: Dictionary) -> Vector2:
	var axes := frame(a)
	var d := (Map.direction(b.x,b.z)-axes.y)*Map.SEA_R
	if d.length_squared()>100000000:
		# Avoid projecting an antipodal object into the same parking spot.
		return Vector2(d.length(),0)
	return Vector2(d.dot(axes.x),d.dot(axes.z))


static func distance(a: Dictionary,b: Dictionary) -> float:
	# A lunar longitude can alias an Earth parking spot after wrapping.
	const MoonSite = preload("res://scripts/world/moon_range/site.gd")
	if MoonSite.contains(a.x) or MoonSite.contains(b.x):
		return INF
	return Map.direction(a.x,a.z).distance_to(Map.direction(b.x,b.z))*Map.SEA_R


static func interpolate(out: Dictionary,a: Dictionary,b: Dictionary,t: float) -> void:
	if t<=0 or (a.x==b.x and a.z==b.z):
		return
	if t>=1:
		out.x = b.x
		out.z = b.z
	else:
		set_up(out,Map.direction(a.x,a.z).lerp(Map.direction(b.x,b.z),t).normalized())


static func surface(map,s: Dictionary) -> Transform3D:
	var basis: Basis = map.basis(s.x,s.z)
	var foot: Vector3 = map.point(s.x,0,s.z)
	# Average the surface normal over the wheelbase and track.
	if absf(s.x)>60 or absf(s.z+60)>60:
		var up := basis.y
		var east: float = map.surface((up+basis.x/Map.SEA_R).normalized())-map.surface((up-basis.x/Map.SEA_R).normalized())
		var south: float = map.surface((up+basis.z/Map.SEA_R).normalized())-map.surface((up-basis.z/Map.SEA_R).normalized())
		var normal := (up-basis.x*east*.5-basis.z*south*.5).normalized()
		basis = Basis(Quaternion(up,normal))*basis
	return Transform3D(basis,foot)


static func spawn(slot: int) -> Dictionary:
	if OS.get_environment("DWS_DUEL")!="1":
		return {"x":SOLO_X,"z":4.0,"h":-PI/2}
	var station := OS.get_environment("DWS_KART_START").split(",")
	var home := {"x":0.0,"z":1.85,"h":0.0}
	if station.size()==2:
		var geo := Map.geographic(float(station[0]),float(station[1]))
		home.x = geo.x
		home.z = geo.y
	move(home,Vector2(-5 if slot==0 else 5,0))
	if slot==1:
		home.h = wrapf(home.h+PI,-PI,PI)
	return home
