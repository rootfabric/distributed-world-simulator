extends Node3D
## A precast façade with two openings. One Slab owns fracture and mass.
## Each tile owns its mesh and collision, sharing boundary samples with neighbours.
const Target = preload("res://scripts/research/fabric_planet/mono_target.gd")
const S = Target.Slab
const TILE := 16
const COUNT := 8
const STRENGTH := 870000.0
var slab := S.new()
var tiles := []
var shader: Shader = preload("res://scripts/research/fabric_planet/m8_finish.gdshader")
var cracks := MeshInstance3D.new()
var live := true
var area := 0.0
var strength := STRENGTH
var force := 0.0
var ratio := 0.0
var builds := 0
var debug := false
var skin := Target.Surface.new()


func setup(cache: Dictionary) -> void:
	slab.openings([Rect2i(9,10,15,14),Rect2i(40,10,15,14)])
	skin.wall = slab
	add_child(cracks)
	for i in COUNT:
		tiles.append(null)
		_replace(i,cache)
	measure()


func _geometry(region: Rect2i) -> PackedVector3Array:
	return Target.Surface.new().build(slab,region)


func _replace(i: int,cache: Dictionary) -> void:
	var region := Rect2i(i%4*TILE,i/4*TILE,TILE,TILE)
	if tiles[i]!=null:
		tiles[i].free()
	var body := StaticBody3D.new()
	add_child(body)
	tiles[i] = body
	builds += 1
	if not cache.has(i):
		var pts := _geometry(region)
		if pts.is_empty():
			return
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(pts)
		var mesh := Target._mesh(pts,Color("d6c7af"))
		var finish := ShaderMaterial.new()
		finish.shader = shader
		mesh.surface_set_material(0,finish)
		cache[i] = [shape,mesh]
	var col := CollisionShape3D.new()
	col.shape = cache[i][0]
	body.add_child(col)
	var view := MeshInstance3D.new()
	view.mesh = cache[i][1]
	body.add_child(view)


func refresh() -> int:
	var dirty := 0
	for id in slab.changed:
		var x := id%S.NX
		var y := id/S.NX
		# Adjacent faces use an average of up to four columns.
		for row in range(maxi(0,y-1)/TILE,mini(S.NY-1,y+1)/TILE+1):
			for col in range(maxi(0,x-1)/TILE,mini(S.NX-1,x+1)/TILE+1):
				dirty |= 1<<(row*4+col)
	var before := builds
	for i in COUNT:
		if dirty & (1<<i):
			_replace(i,{})
	skin.corners.clear()
	overlay(debug)
	return builds-before


func overlay(on: bool) -> void:
	debug = on
	cracks.mesh = Target._mesh(skin.lines(on),Color("ff8334" if on else "392821"))


# The weakest horizontal section transmits compression. Account for
# through cracks and the smaller contact depth across each horizontal joint.
func measure() -> void:
	var units := PackedInt32Array()
	units.resize(S.NY)
	units.fill(S.NX*S.L)
	for id in slab.depth:
		var loss: int = slab.depth[id]
		units[id/S.NX] -= loss
		if id+S.NX<S.N:
			units[id/S.NX+1] -= maxi(0,loss-slab.depth.get(id+S.NX,0))
	for key in slab.bonds:
		if key%2 or slab.bonds[key]<1:
			continue
		var row: int = (key>>1)/(S.NX+1)
		var i: int = row*S.NX+(key>>1)%(S.NX+1)
		if row>0 and row<S.NY:
			units[row] -= S.L-maxi(slab.depth.get(i,0),slab.depth.get(i-S.NX,0))
	area = units[0]
	for u in units:
		area = minf(area,u)
	area *= S.P*S.DZ


func loaded(above_kg: float) -> bool:
	force = (slab.mass+above_kg)*9.81
	ratio = force/(strength*area) if area>0 else 0.0
	return area<=0 or ratio>1.0


func detach() -> void:
	live = false
	for tile in tiles:
		tile.free()
	tiles.clear()
	cracks.mesh = null
