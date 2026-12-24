extends SceneTree
## Inspect the actual surface triangles (no visual skirts or loose debris).
const Lab = preload("res://scripts/research/surface_cave/stream_lab.gd")
const Grid = Lab.Grid
const Detail = Lab.TreeScript.Detail
var grid := Grid.new()
var dummy := {}
var area := 0.0
var footprint := 0.0
var underside := 0.0
var walls := 0.0
var loose := 0
var islands := 0
var worst := 0.0
var tiles := 0
var max_pieces := 0


func _root(links: PackedInt32Array, i: int) -> int:
	while links[i]!=i:
		links[i] = links[links[i]]
		i = links[i]
	return i


func _inspect(k: Vector4i) -> void:
	var detail := Detail.new()
	var tile := detail.build(grid,Grid.children(k)[0],grid.build(k,dummy))
	var pts: PackedVector3Array = tile.mesh[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = tile.mesh[Mesh.ARRAY_INDEX]
	var links := PackedInt32Array()
	links.resize(pts.size()-4*Detail.CELLS)
	for i in links.size(): links[i] = i
	var down := 0.0
	var plan := 0.0
	for t in range(0,idx.size()-24*Detail.CELLS,3):
		var a := idx[t]
		var b := idx[t+1]
		var c := idx[t+2]
		var root_a := _root(links,a)
		links[_root(links,b)] = root_a
		links[_root(links,c)] = root_a
		var face := (pts[c]-pts[a]).cross(pts[b]-pts[a])*.5
		var projected := face.dot(detail.frame.y)
		plan += projected
		down += maxf(0,-projected)
		area += face.length()
		if absf(projected)<.45*face.length(): walls += face.length()
	var connected := {}
	for i in detail.perimeter: connected[_root(links,i)] = true
	var other := {}
	for t in range(idx.size()-24*Detail.CELLS):
		var group := _root(links,idx[t])
		if not connected.has(group): other[group] = true
	islands += other.size()
	tiles += 1
	loose += tile.pieces.size()
	max_pieces = maxi(max_pieces,tile.pieces.size())
	footprint += plan
	underside += down
	worst = maxf(worst,down/plan)
	print(k," plan=",snappedf(plan,.01)," underside=",snappedf(down,.01)," islands=",other.size()," detached=",tile.pieces.size())


# Three lips with the same rock behind them. Only the thick, low one
# has a stable profile. The other two are a thin plate and a high shelf.
func _support() -> bool:
	var v := Detail.V.new(Detail.N)
	var roots := PackedInt32Array()
	roots.resize(v.high.size())
	roots.fill(10)
	v.high.fill(10)
	var p := 10*Detail.N+10
	for i in 3:
		var j := p+4*i
		roots[j-1] = 20
		v.high[j-1] = 20
		v.high[j] = [15,13,18][i]
		for k in range(21):
			v.density[(j-1)*Detail.V.H+k] = 255
		for k in range(v.high[j]+1):
			if k<=10 or k>=(16 if i==2 else 13):
				v.density[j*Detail.V.H+k] = 255
	Detail.new()._settle_ledges(v,roots)
	return (v.high[p]==15 and not v.solid(p*Detail.V.H+12)
		and v.high[p+4]==10 and v.high[p+8]==10)


func _initialize() -> void:
	var seed_value := 20260727 if "--alternate" in OS.get_cmdline_user_args() else 20260726
	for erosion in [false,true]:
		if not grid.setup(true,erosion,seed_value):
			quit(1)
			return
		dummy = {"points":PackedVector3Array(),"mesh":grid.build(Vector4i.ZERO,{}).mesh}
		dummy.points.resize(Grid.W*Grid.W)
		for x in [58088,58090,58091]:
			for y in [104927,104928]:
				_inspect(Vector4i(4,Grid.LAST,x,y))
		for x in [92537,92538]:
			_inspect(Vector4i(1,Grid.LAST,x,19786))
	var supported := _support()
	print("LEDGES tiles=",tiles," seed=",seed_value," support=",supported," plan=",footprint," area=",area," walls=",walls," underside=",underside," worst=",worst," islands=",islands," detached=",loose)
	# Upper bounds on downward projected area plus a lower bound on
	# steep walls guard against flattening the entire mountainside.
	var ok := footprint>0 and islands==0 and loose>0 and max_pieces<=2 and supported
	ok = ok and underside<.02*footprint and worst<.04 and walls>.25*footprint
	quit(0 if ok else 1)
