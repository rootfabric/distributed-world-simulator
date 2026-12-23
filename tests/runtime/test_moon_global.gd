extends SceneTree
const Terrain = preload("res://scripts/world/moon_range/terrain.gd")
const Chart = preload("res://scripts/world/moon_range/chart.gd")
const Stream = preload("res://scripts/world/moon_range/stream.gd")
const Site = preload("res://scripts/world/moon_range/site.gd")
const Hill = preload("res://scripts/world/earth/hill/hill_field.gd")
const Move = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
var failures := 0


func check(value: bool,label: String) -> void:
	if not value:
		failures += 1
		printerr("FAILED ",label)


class Sink:
	var tiles := {}
	func update_tiles(changes: Dictionary) -> void:
		for key in changes:
			if changes[key].is_empty():
				tiles.erase(key)
			else:
				tiles[key] = changes[key]


func _initialize() -> void:
	call_deferred("run")


func check_rim(chart: Chart, fill := false) -> void:
	# Dig through the shared face between the last 25 cm hill tile and
	# the first 12.5 cm streamed tile. Every internal edge must be paired.
	var soil := Terrain.new()
	soil.map = chart
	soil.field.lunar_chart = chart
	soil.field.hill = Hill.new()
	soil.field.hill.lunar = true
	var batch := Stream.Batch.new()
	batch.field.lunar_chart = chart
	var center := Vector3(-7.516,.116,-20.816) if fill else Vector3(-8.,.36,-21.)
	var stroke := Vector4(center.x,center.y,center.z,-.5 if fill else 1.)
	for k in Terrain.Field.affected(center):
		soil.field.cuts[k] = PackedVector4Array([stroke])
	batch.field.cuts = soil.field.cuts
	var left := Vector3i(-5,-1,-11)
	var right := Vector3i(-4,-1,-11)
	var faces := {}
	for step in [Vector3i.ZERO,Vector3i.UP]:
		batch.keys[right+step] = 1
		faces[left+step] = Stream.Net.new().build(soil.field,left+step)
	batch.build()
	faces.merge(batch.results)
	var edges := {}
	for key in faces:
		var mesh: Dictionary = faces[key]
		for i in range(0,mesh.indices.size(),3):
			for j in 3:
				var a := Vector3i((mesh.vertices[mesh.indices[i+j]]*100000.+Vector3(key)*200000.).round())
				var b := Vector3i((mesh.vertices[mesh.indices[i+(j+1)%3]]*100000.+Vector3(key)*200000.).round())
				if a == b:
					continue
				var midpoint := Vector3(a+b)*.000005
				if absf(midpoint.x+8.) > .35 or absf(midpoint.z+21.) > .66:
					continue
				var edge := [a,b] if a<b else [b,a]
				edges[edge] = edges.get(edge,0)+1
	var missing := edges.values().count(1)
	print("mixed LOD fill=",fill," edges=",edges.size()," unpaired=",missing)
	check(not edges.is_empty() and missing == 0,"sealed hill boundary")


func check_deep(chart: Chart) -> void:
	var ground := Terrain.new()
	ground.map = chart
	ground.field.lunar_chart = chart
	var base := chart.geographic(-81.,-42.,0.)
	var feet := base.origin
	var actor := "test"
	var layers := ""
	var start := Time.get_ticks_msec()
	for i in 7:
		var local := chart.inverse(feet)
		var row := {"position":{"x":local.x,"y":local.y,"z":local.z},"orientation_yaw":0.,"transport_session_id":actor}
		ground._next_hit.clear() # Test soil layers independently of the tool cooldown.
		var packet := ground.excavate(actor,row,-1.35,i+1,"shovel",[feet])
		check(packet.has("notice"),"deep stroke")
		layers += packet.get("notice","")
		feet = ground.trace(feet+base.basis.y*.1,-base.basis.y,3.)
		if not feet.is_finite():
			check(false,"bottom")
			return
	print("shaft depth=",(base.origin-feet).dot(base.basis.y)," time ms=",Time.get_ticks_msec()-start)
	check(chart.distance(feet)<-4.,"deep shaft")
	for id in [Terrain.Materials.LOOSE,Terrain.Materials.HARD,Terrain.Materials.BRECCIA,Terrain.Materials.ROCK]:
		check(layers.contains(Terrain.Materials.TYPES[id].label),"layer "+id)


func run() -> void:
	var path := "user://lunar-test-%s-%s" % [OS.get_process_id(),Time.get_ticks_usec()]
	var soil := Terrain.new()
	soil.map = Chart.new()
	check_rim(soil.map)
	check_rim(soil.map,true)
	check_deep(soil.map)
	soil.field.lunar_chart = soil.map
	check(soil.open_lunar(path),"open")
	var client := Terrain.new()
	client.map = soil.map
	client.field.lunar_chart = soil.map
	var stream := Stream.new()
	var sink := Sink.new()
	var points := []
	var locations := [Vector2(32.5,151),Vector2(-81,-42),Vector2(0,180),Vector2(90,0),
		Vector2(-90,0),Vector2(0,.02),Vector2(18,-179.99999),Vector2(0,0)]
	for i in locations.size():
		var coord: Vector2 = locations[i]
		var at: Transform3D = soil.map.geographic(coord.x,coord.y,0.)
		var site := at.origin
		points.append(site)
		var p: Vector3 = soil.map.inverse(site)
		check(site.distance_to(soil.map.point(p.x,p.y,p.z)) < .00001,"roundtrip %d" % i)
		check(absf(soil.distance(site)) < .00001,"surface")
		var actor := "actor"+str(i)
		var row := {"position":{"x":p.x,"y":.002,"z":p.z},"orientation_yaw":0.,"transport_session_id":actor}
		var t := Time.get_ticks_usec()
		var packet := soil.excavate(actor,row,-1.32,1,"shovel",[site])
		print("dig ",coord," us=",Time.get_ticks_usec()-t," ",packet.get("notice",packet.get("reject","")))
		check(packet.has("data") and client.receive(packet),"delta %d" % i)
		check(not client.receive(packet),"duplicate")
		check(soil.distance(site)>.5 and is_equal_approx(soil.distance(site),client.distance(site)),"hole")
		check(soil.excavate(actor,row,-1.32,1,"shovel",[]).is_empty(),"replay")
		if i == 0 or i == 2:
			var start := Time.get_ticks_msec()
			stream.update(client,sink,site)
			while stream.task >= 0 and Time.get_ticks_msec()-start < 9000:
				await process_frame
				stream.update(client,sink,site)
			var faces := 0
			for data in sink.tiles.values():
				faces += data.indices.size()/3
			print("async ms=",Time.get_ticks_msec()-start," tiles=",sink.tiles.size()," faces=",faces)
			check(stream.pending.is_empty() and faces > 60,"mesh ready")
	# Exercise multiple persistence segments and page replay.
	for i in range(8,36):
		var pos: Transform3D = soil.map.geographic(20.,i*3.,0.)
		var p: Vector3 = soil.map.inverse(pos.origin)
		var actor := "actor"+str(i)
		var row := {"position":{"x":p.x,"y":.01,"z":p.z},"orientation_yaw":0.,"transport_session_id":actor}
		check(soil.excavate(actor,row,-1.32,1,"pickaxe",[]).has("data"),"page stroke")
	# A new deposit must debit a real balance, survive replay and not trap a player.
	var pad := Vector3(22.,0.,2.)
	var coords: Vector3 = soil.map.inverse(pad)
	var depositor := {"position":{"x":coords.x,"y":.002,"z":coords.z},
		"orientation_yaw":0.,"transport_session_id":"actor7"}
	var stock: int = soil.inventory["actor7"]
	soil._next_hit.clear()
	var blocked := soil.excavate("actor7",depositor,-1.32,2,"fill",[pad])
	check(blocked.has("reject") and stock == soil.inventory["actor7"],"cannot bury feet")
	var fill := soil.excavate("actor7",depositor,-.7,3,"fill",[pad])
	check(fill.has("data") and stock > soil.inventory["actor7"],"debit")
	var mound := pad + Vector3(0,.22,-1.75)
	check(soil.distance(mound)<0.,"mound")
	points.append(mound)
	# A short eastward stride must cross 180 degrees without switching bodies.
	soil.hill = Hill.new()
	soil.hill.lunar = true
	Move.moon_floor = soil
	var edge: float = Site.X + PI * soil.map.datum - .06
	var old := {"position":{"x":edge,"y":0.,"z":500.}}
	var next := {"position":{"x":edge+.15,"y":0.,"z":500.},"velocity":{"x":1.,"y":0.,"z":0.}}
	Move.new().project_excavation(old,next,{},.05)
	check(Site.contains(next.position.x) and next.position.x<Site.X,"antimeridian")
	var step: Vector3 = soil.map.point(next.position.x,next.position.y,next.position.z)-soil.map.point(edge,0.,500.)
	check(step.length()>.14 and step.length()<.3,"local stride")
	for pole in [-1.,1.]:
		var z: float = -pole*(PI*soil.map.datum*.5-.04)
		var start: Vector3 = soil.map.point(Site.X,0.,z)
		var heading: Vector3 = soil.map.basis(Site.X,z).z * -pole
		var state := {"position":{"x":Site.X,"y":0.,"z":z},"velocity":{"x":0.,"y":0.,"z":0.}}
		var progress := 0.
		for i in 12:
			var projected := state.duplicate(true)
			projected.position.z -= pole*.1
			Move.new().project_excavation(state,projected,{},.05)
			state = projected
			var at: Dictionary = state.position
			var position: Vector3 = soil.map.point(at.x,at.y,at.z)
			progress = (position-start).dot(heading)
		print("pole ",pole," 12 strides forward=",progress)
		check(progress>1.18 and progress<1.22,"pole transit")
	Move.moon_floor = null
	var restored := Terrain.new()
	restored.map = soil.map
	restored.field.lunar_chart = soil.map
	check(restored.open_lunar(path),"reopen")
	var late := Terrain.new()
	late.map = soil.map
	late.field.lunar_chart = soil.map
	for frame in restored.join_frames():
		check(late.receive(frame),"late join")
	check(restored.inventory == soil.inventory and late.inventory == restored.inventory,"inventory")
	check(restored.revision == 37 and late.revision == 37 and late.checksum == soil.checksum,"revision")
	for p in points:
		check(restored.distance(p) == soil.distance(p) and late.distance(p) == soil.distance(p),"saved surface")
	var bytes := restored.archive.pages[0].duplicate()
	bytes[12] ^= 1
	check(Terrain.Archive.decode(bytes,0).is_empty(),"corrupt page")
	stream.finish()
	for i in restored.archive.pages.size():
		DirAccess.remove_absolute(restored.archive.file(i))
	DirAccess.remove_absolute(restored.archive.root)
	print("GLOBAL MOON failures=",failures)
	quit(int(failures>0))
