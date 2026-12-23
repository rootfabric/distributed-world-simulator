extends "res://scripts/research/fabric_planet/m8_wall.gd"
const Steel = preload("building_steel.gd")


func _geometry(region: Rect2i) -> PackedVector3Array:
	var pts := super._geometry(region)
	if slab is Steel:
		slab.warp(pts)
	return pts


func measure() -> void:
	super.measure()
	if slab is Steel and not slab.offset.is_empty():
		# Bent webs lose axial capacity even before they tear.
		var widths := PackedFloat64Array()
		widths.resize(S.NY)
		widths.fill(S.NX)
		for id in slab.depth:
			var factor := 1.0 if slab.depth[id]==S.L else minf(0.95,slab.offset.get(id,0.0)/S.D)
			widths[id/S.NX] -= factor
		for width in widths:
			area = minf(area,width*S.P*S.D)


func overlay(on: bool) -> void:
	if not slab is Steel:
		super.overlay(on)
		return
	debug = on
	var pts := PackedVector3Array()
	if on:
		for id in slab.offset:
			if slab.surface(id)<=0:
				continue
			var xy := S.point(id)
			var at := Vector3(xy.x,xy.y,S.D+0.01)
			pts.append_array([at+Vector3.LEFT*0.022,at+Vector3.UP*0.028,at+Vector3.RIGHT*0.022])
		slab.warp(pts)
	cracks.mesh = Target._mesh(pts,Color("ff9a36"))
