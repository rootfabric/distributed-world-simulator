extends "res://scripts/research/fabric_planet/mono_slab.gd"
## Stiffened steel panel with 10% solid volume. Plastic work accumulates
## before a cell tears through. No brittle crack propagation.
const Catalog = preload("sheet_catalog.gd")
const FILL := 0.10
var profile := Catalog.get_profile("steel")
var offset := {}
var released_work := {}
var peak := 0.0


func _init() -> void:
	super(0,Catalog.get_profile("steel").density*FILL)


func _radius(energy: float) -> float:
	return minf(0.98,0.52+sqrt(energy)*0.0014)


func _crack(_at: Vector2,_r: float,_energy: float) -> void:
	pass


func _cut(id: int,amount: int) -> int:
	if offset.has(id):
		released_work[id] = strain.get(id,0.0)
	return super._cut(id,amount)


func _damage(id: int,numerator: float,total: float) -> int:
	var work := numerator/(total*VOX*L*density)
	if work<=profile.dent:
		return 0
	var amount: float = strain.get(id,0.0)+work-profile.dent
	if amount>=profile.tear-profile.dent:
		offset.erase(id)
		return L
	strain[id] = amount
	var yield_work: float = profile.bend-profile.dent
	var dent := 0.035*minf(1.0,amount/yield_work)
	var fold: float = maxf(0,amount-yield_work)/(profile.tear-profile.bend)
	var shift: float = dent+profile.flex*profile.travel_mm*0.001*sqrt(fold)
	offset[id] = shift
	peak = maxf(peak,shift)
	# Force fine tessellation on both sides without removing any mass.
	depth[id] = 0
	changed.append(id)
	return 0


func warp(pts: PackedVector3Array) -> void:
	if offset.is_empty():
		return
	var lookup := {}
	for n in pts.size():
		var p := pts[n]
		var x := roundi(p.x/P)
		var y := roundi(p.y/P)
		var key := x+y*(NX+1)
		if not lookup.has(key):
			var sum := 0.0
			var count := 0
			for row in range(maxi(0,y-1),mini(NY,y+1)):
				for col in range(maxi(0,x-1),mini(NX,x+1)):
					var i := row*NX+col
					if surface(i)>0:
						sum += offset.get(i,0.0)
						count += 1
			lookup[key] = sum/maxi(1,count)
		p.z -= lookup[key]
		pts[n] = p
