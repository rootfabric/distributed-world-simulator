extends "res://tests/research/fabric_planet/rubble_bench_test.gd"
## Capture one fully settled layout per height. Never persist Nodes, RIDs,
## triangle caches or solver state. The older revision runs this driver too.
const Piece = Tower.FragmentPanel
const FIELDS := ["bonds","broken","voids","depth","rear","strain","detached_strain","holes",
	"mass","material_kg","moment","center","boxes","offset","peak","free_panel"]
const FIXTURE := "res://validation/planet-rubble-p7-p11/settled.bin"


func anchors(b: Tower) -> Dictionary:
	var ids := {}
	for node in scene.get_children():
		if node.has_meta("ground"):
			ids["ground"] = node.get_instance_id()
	for i in b.walls.size():
		if b.walls[i].live:
			for j in b.walls[i].tiles.size():
				ids["wall%d/%d"%[i,j]] = b.walls[i].tiles[j].get_instance_id()
	for key in b.ends:
		ids["end%d"%key] = b.ends[key].body.get_instance_id()
	return ids


func capture(b: Tower) -> Array:
	var ids := anchors(b)
	var tags := {}
	var rows := []
	for g in b.debris.parked:
		tags[g.tag] = tags.size()
	for g in b.debris.parked:
		var p: Piece = g.panel
		var data := {}
		for key in FIELDS:
			if key in p.source:
				data[key] = p.source.get(key)
		var supports := []
		for tag in g.supports:
			if tags.has(tag):
				supports.append(tags[tag])
		var roots := []
		for id in g.anchors:
			if is_instance_id_valid(id):
				check(ids.values().has(id),"known support")
				roots.append(ids.find_key(id))
		rows.append({"pose":g.body.transform,"color":g.color,"kg":g.kg,"parts":g.parts,
			"spans":p.spans,"main":is_same(p.spans,p.source.boxes),"frame":p.frame,
			"scale":p.scale,"side":p.side,"center":p.center,"data":data,
			"roots":roots,"supports":supports})
	return rows


func record() -> void:
	var layouts := {}
	for levels in [3,5]:
		scene.floors = levels
		scene.top = false
		scene.power = 1
		scene.reset(false)
		await physics_frame
		for i in 3:
			scene._guide()
			await settle()
		layouts[levels] = {}
		for b in scene.models:
			check(b.deck_losses==levels and b.debris.active.is_empty(),"settled")
			var rows := capture(b)
			var live := []
			for i in b.walls.size():
				if b.walls[i].live:
					live.append(i)
					check(b.walls[i].slab.revision==0,"untouched wall")
			layouts[levels][b.material_id] = {"rows":rows,"live":live,"ends":b.ends.keys()}
			print("CAPTURE ",levels," ",b.material_id," rows=",rows.size()," walls=",b.broken_walls)
	if not errors:
		var file := FileAccess.open(OS.get_environment("RUBBLE_CAPTURE"),FileAccess.WRITE)
		file.store_buffer(var_to_bytes(layouts).compress(FileAccess.COMPRESSION_DEFLATE))
		file.close()


func restore(b: Tower,layout: Dictionary) -> void:
	# Recreate surviving undamaged supports and their shape identities.
	var rows: Array = layout.rows
	b.stock = 0
	for i in b.walls.size():
		if not layout.live.has(i):
			b.walls[i].detach()
		else:
			b.stock += b.walls[i].slab.mass
	for deck in b.decks.values():
		deck.free()
	b.decks.clear()
	for key in b.ends.keys():
		if not layout.ends.has(key):
			b.ends[key].body.free()
			b.ends.erase(key)
		else:
			b.stock += b.ends[key].kg
	var ids := anchors(b)
	b.deck_losses = scene.floors
	for row in rows:
		var s := Tower.Steel.new() if b.material_id=="steel" else Tower.Slab.new(int(b.material_id=="stone"))
		for key in row.data:
			if key=="boxes":
				s.boxes.assign(row.data[key])
			else:
				s.set(key,row.data[key])
		var p := Piece.new(s,s.boxes if row.main else row.spans)
		p.frame = row.frame
		p.scale = row.scale
		p.side = row.side
		p.center = row.center
		p.compile_piece([],Vector3.ZERO,row.color,false)
		var body := b.debris._formed_body(p,row.pose,true) as RigidBody3D
		body.mass = row.kg
		var g := {"body":body,"tag":body.get_instance_id(),"parts":row.parts,"kg":row.kg,
			"color":row.color,"rho":b.debris.density,"form":p,"panel":p,"material_id":b.material_id,
			"damage_j":0.0,"age":0,"seat":-1,"prepared":true,"supports":{},"anchors":{}}
		body.set_meta("fragment",g)
		b.debris.park(g)
		b.stock += g.kg
	# Discard incidental contacts from the reconstruction, then restore links
	# by stable row indices rather than process-specific instance IDs.
	b.pile.above.clear()
	if "anchored_by" in b.pile:
		b.pile.anchored_by.clear()
	for i in rows.size():
		var g: Dictionary = b.debris.parked[i]
		g.supports.clear()
		g.anchors.clear()
		for key in rows[i].roots:
			g.anchors[ids[key]] = true
		for j in rows[i].supports:
			var tag: int = b.debris.parked[j].tag
			g.supports[tag] = true
			if b.pile.has_method("register_links"):
				continue
			if not b.pile.above.has(tag):
				b.pile.above[tag] = {}
			b.pile.above[tag][g.tag] = true
		if b.pile.has_method("register_links"):
			b.pile.register_links(g)
	check(capture(b)==rows,"round trip "+b.material_id)


func replay() -> void:
	var path := OS.get_environment("RUBBLE_LAYOUT")
	var bytes := FileAccess.get_file_as_bytes(path if path else FIXTURE)
	var layouts: Dictionary = bytes_to_var(bytes.decompress_dynamic(64000000,FileAccess.COMPRESSION_DEFLATE))
	for levels in [3,5]:
		scene.floors = levels
		scene.reset(false)
		for b in scene.models:
			restore(b,layouts[levels][b.material_id])
		await physics_frame
		for b in scene.models:
			print("START ",levels," ",b.material_id," rows=",b.debris.parked.size()," mass=",b.stock)
			await series(b,levels)
	check(cases==6,"restored all six piles")


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	if OS.has_environment("RUBBLE_CAPTURE"):
		await record()
	else:
		await replay()
	print("LAYOUT failures=",errors)
	scene.free()
	quit(1 if errors else 0)
