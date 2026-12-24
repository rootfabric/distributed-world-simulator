extends RefCounted

const Parts = preload("parts.gd")
const Blueprint = Parts.Blueprint
const SOLID_LIMIT := 384
var library := Blueprint.new()
var surfaces := preload("building_surfaces.gd").new()
const LIMIT := 144
const REACH := 8.0
const MIN_X := 7.0
const MAX_X := 23.0
const MIN_Z := -6.0
const MAX_Z := 10.0
const SPAWNS := [Vector3(12,0,3),Vector3(14.8,0,3)]
const LIGHT := [
	{"id":1,"k":"board","x":0,"y":0,"z":0,"t":0,"parent":0},
	{"id":2,"k":"lamp","x":0,"y":82,"z":11,"t":0,"parent":1},
	{"id":3,"k":"battery","x":-19,"y":16,"z":13,"t":0,"parent":1},
	{"id":4,"k":"switch","x":30,"y":27,"z":7,"t":0,"parent":1}
]
var rows := []
var revision := 0
var serial := 0
var books := {}
var held := {}
var undo := {}
var shapes := {}


func rebuild() -> void:
	shapes.clear()
	for row in rows:
		shapes[row.id] = Parts.boxes(row)


func load_frame(frame: Dictionary) -> void:
	rows = frame.rows
	revision = frame.rev
	serial = frame.serial
	rebuild()


func snapshot() -> Dictionary:
	return {"rev":revision,"serial":serial,"rows":rows.duplicate(true)}


func get_part(id: int) -> Dictionary:
	for row in rows:
		if row.id == id:
			return row
	return {}


func subtree(id: int) -> Array:
	var result := []
	var ids := {id:true}
	for row in rows:
		if row.id == id or ids.has(row.parent):
			ids[row.id] = true
			result.append(row)
	return result


static func expand(spec: Dictionary, start: int, template: Array = [], preserve := false) -> Array:
	if spec.k=="light":
		template = LIGHT
	if template.is_empty():
		var row := spec.duplicate()
		row["id"] = start+1
		return [row]
	var root: Dictionary = template[0]
	var basis := Parts.rotation(spec.t)*Parts.rotation(root.t).transposed()
	var mapping := {}
	var result := []
	for old in template:
		var offset := basis * Vector3(old.x-root.x,old.y-root.y,old.z-root.z)
		var id: int = old.id if preserve else start+result.size()+1
		mapping[old.id] = id
		var moved: Dictionary = old.duplicate(true)
		moved.merge({"k":old.k,"id":id,"x":spec.x+roundi(offset.x),"y":spec.y+roundi(offset.y),
			"z":spec.z+roundi(offset.z),"t":Parts.pose_id(basis*Parts.rotation(old.t)),
			"parent":spec.parent if old.id==root.id else mapping[old.parent]},true)
		result.append(moved)
	return result


static func near(box: AABB, feet: Vector3) -> bool:
	var eye := feet+Vector3.UP*1.5
	return eye.distance_to(eye.clamp(box.position,box.end)) <= REACH


static func padded(box: AABB) -> AABB:
	return AABB(box.position-Vector3(.29,0,.29),box.size+Vector3(.58,0,.58))


static func occupied(box: AABB, players: Array) -> bool:
	var b := padded(box)
	for p: Vector3 in players:
		if p.y+.03 < b.end.y and p.y+1.78 > b.position.y and p.x>b.position.x and p.x<b.end.x and p.z>b.position.z and p.z<b.end.z:
			return true
	return false


# Coplanar faces must share area. Overlapping corners and point contacts cannot carry a mount.
static func contact(a: AABB, b: AABB, side: bool, tolerance := .001) -> bool:
	var span := a.end.min(b.end)-a.position.max(b.position)
	if absf(a.position.y-b.end.y)<tolerance and span.x>.009 and span.z>.009:
		return true
	if not side:
		return false
	if absf(b.position.y-a.end.y)<tolerance and span.x>.009 and span.z>.009:
		return true
	for k in [0,2]:
		if span.y>.009 and span[2-k]>.009 and (absf(a.position[k]-b.end[k])<tolerance or absf(b.position[k]-a.end[k])<tolerance):
			return true
	return false


func attached(boxes: Array,parent: int,base: Array) -> bool:
	if parent<0:
		if not surfaces.sites.has(parent):
			return false
		base = surfaces.sites[parent].boxes
	for box in boxes:
		for support in base:
			# Some FABRIC faces lie between whole centimetres. The snapped
			# coordinate is rounded away from the solid by less than 1 cm.
			if contact(box,support,true,.009999 if parent<0 else .001):
				return true
	return false


func ray(origin: Vector3, direction: Vector3, reach := REACH) -> Dictionary:
	var at := origin+direction*reach
	var normal := Vector3.UP
	var id := 0
	var index := -1
	var face := AABB()
	if direction.y<-.001:
		at = origin+direction*minf(reach,-origin.y/direction.y)
	for key in shapes:
		for i in shapes[key].size():
			var box: AABB = shapes[key][i]
			var hit = box.intersects_ray(origin,direction)
			if hit==null or origin.distance_squared_to(hit)>=origin.distance_squared_to(at)+.000001:
				continue
			var row := get_part(key)
			var source := Parts.source_index(row,i)
			if row.get("k")=="section" and row.pieces[source][0] in Blueprint.Catalog.NAMES:
				var piece: Array = row.pieces[source]
				hit = Blueprint.Catalog.hit(piece[0],box,Parts.rotation(row.t)*Blueprint.Geo.orientation(piece),origin,direction)
			if hit==null or origin.distance_squared_to(hit)>=origin.distance_squared_to(at)+.000001:
				continue
			at = hit
			index = source
			id = key
			face = box
			var local := (at-box.get_center())/box.size
			var axis := local.abs().max_axis_index()
			normal = Vector3.ZERO
			normal[axis] = signf(local[axis])
	var support := surfaces.ray(origin,at)
	if not support.is_empty():
		return support
	return {"at":at,"normal":normal,"id":id,"face":face,"index":index}


# A strike is a server event, never a client-supplied damage amount.
# Rebuild the physical projection and prune dependent mounts in one revision.
func impact(hit: Dictionary,joules: float) -> Dictionary:
	var row := get_part(hit.id).duplicate(true)
	if row.is_empty():
		return {}
	var source: Array = Parts.original(row)[hit.index]
	var key := str(hit.index)
	var damage: Dictionary = row.get("damage",{})
	var normal: Vector3 = Parts.rotation(row.t).transposed()*hit.normal
	var state := Blueprint.Stock.impact(source,damage.get(key,{}),normal,joules)
	damage[key] = state
	row["damage"] = damage
	if state.stage=="broken":
		_detach_fragments(row)
	var surviving := Parts.boxes(row)
	var removed := {}
	var kept := []
	for old in rows:
		var current: Dictionary = row if old.id==row.id else old
		var unsupported := removed.has(current.parent)
		if current.id==row.id:
			unsupported = surviving.is_empty() or (row.parent!=0 and not attached(surviving,row.parent,shapes.get(row.parent,[])))
		elif current.parent==row.id:
			unsupported = unsupported or not attached(shapes[current.id],row.id,surviving)
		if unsupported:
			removed[current.id] = true
			continue
		kept.append(current)
	rows = kept
	undo.clear()
	revision += 1
	rebuild()
	return {"row":row.id,"piece":hit.index+1,"stage":state.stage,"material":state.material,"work":state.work}


# Retain islands with a path to ground or to the original mounting face.
# A broken stem cannot hold a floating top inside a single saved section.
func _detach_fragments(row: Dictionary) -> void:
	var boxes := Parts.boxes(row)
	var supported := []
	var loose := {}
	for i in boxes.size():
		var box: AABB = boxes[i]
		if (row.parent==0 and box.position.y<.001) or (row.parent!=0 and attached([box],row.parent,shapes.get(row.parent,[]))):
			supported.append(i)
		else:
			loose[i] = Parts.source_index(row,i)
	var cursor := 0
	while cursor<supported.size() and not loose.is_empty():
		var index: int = supported[cursor]
		cursor += 1
		for i in loose.keys():
			if _touches([boxes[index]],[boxes[i]]):
				supported.append(i)
				loose.erase(i)
	for index in loose.values():
		row.damage[str(index)] = {"stage":"broken"}


func _lost_mount(row: Dictionary,boxes: Array) -> bool:
	if row.parent<0 and not attached(boxes,row.parent,[]):
		return true
	for box in boxes:
		if surfaces.blocked(box):
			return true
	return false


# A missing wall cannot keep a floating sign or its fixtures alive. A reset
# can also put solid material back into a previously open breach.
func reconcile_mounts() -> bool:
	var removed := {}
	for row in rows:
		if removed.has(row.parent) or _lost_mount(row,shapes[row.id]):
			removed[row.id] = true
	if removed.is_empty():
		return false
	rows = rows.filter(func(row):return not removed.has(row.id))
	undo.clear()
	revision += 1
	rebuild()
	return true


func check(group: Array, feet: Vector3, players: Array) -> String:
	if group.is_empty():
		return "Выберите заготовку"
	if rows.size()+group.size()>LIMIT:
		return "Достигнут предел деталей"
	var cost := 0
	for current in rows:
		cost += current.get("pieces",[]).size()
	for current in group:
		cost += current.get("pieces",[]).size()
	if cost>SOLID_LIMIT:
		return "Слишком много примитивов в мастерской"
	var added := {}
	for row in group:
		var boxes := Parts.boxes(row)
		var free: bool = row.parent==0
		var supported: bool = free and row.k!="roof" and absf(Parts.envelope(row).position.y)<.001
		var ground_tile: bool = row.k=="floor" and free and row.t<4 and row.y==0
		supported = supported or ground_tile
		var base: Array = added.get(row.parent,shapes.get(row.parent,[]))
		for box: AABB in boxes:
			var outside := box.position.x<MIN_X-.001 or box.end.x>MAX_X+.001 or box.position.z<MIN_Z-.001 or box.end.z>MAX_Z+.001 or box.end.y>7.5
			if (outside and not surfaces.contains(box)) or box.position.y<(-.081 if ground_tile else -.001):
				return "Граница мастерской"
			if not near(box,feet):
				return "Подойдите ближе"
			if occupied(box,players) or occupied(box,SPAWNS):
				return "Здесь стоит игрок"
			if row.k=="section":
				for prior in added.values():
					for other in prior:
						if box.grow(-.0005).intersects(other):
							return "Секции пересекаются"
			if surfaces.blocked(box):
				return "Место занято зданием"
			for existing in rows:
				if row.t<4 and existing.t<4 and existing.k in Parts.PANELS and row.k in Parts.PANELS and (existing.t+row.t)%2==1:
					# Two wall ends share the corner post, but cannot cross in the middle.
					var gap := (Parts.pose(row).origin-Parts.pose(existing).origin).abs()
					if absf(gap.x-1)<.001 and absf(gap.z-1)<.001:
						continue
				for other: AABB in shapes[existing.id]:
					if box.grow(-.0005).intersects(other):
						return "Место занято"
		if not supported and (free or not attached(boxes,row.parent,base)):
			return "Нужна опора или крепление"
		added[row.id] = boxes
	return ""


func _reachable(group: Array, feet: Vector3) -> bool:
	for row in group:
		for box in shapes[row.id]:
			if not near(box,feet):
				return false
	return true


static func valid(args: Array) -> bool:
	if args.is_empty() or args.size()>Blueprint.LIMIT+2:
		return false
	for value in args:
		if not value is String or value.length()>88:
			return false
	if args[0] in ["save","group"]:
		return args.size()>=3 and Blueprint.name_ok(args[1])
	if args[0] in ["use","forget"]:
		return args.size()==2 and Blueprint.name_ok(args[1])
	if args[0] in ["room","cabin"]:
		if args.size()!=6:
			return false
		for i in range(1,6):
			if args[i].length()>6 or not args[i].is_valid_int():
				return false
		return int(args[3]) in range(4) and int(args[4]) in range(2,5) and int(args[5]) in range(1,5)
	if args.size()==1:
		return args[0]=="undo"
	if args.size()==2:
		return args[0] in ["copy","take","remove"] and args[1].is_valid_int()
	if args.size()!=7 or args[0]!="put" or not (Parts.LABELS.has(args[1]) or args[1] in ["copy","held"]):
		return false
	for i in [2,3,4,6]:
		if args[i].length()>8 or not args[i].is_valid_int():
			return false
	# Negative parents are dereferenced only against the authoritative site map.
	return Parts.parse_turn(args[5])>=0


# Traverse actual shared faces as well as explicit mounts. Independent floor
# tiles and adjoining wall sections do not necessarily share a parent id.
func connected_ids(start: int) -> Array:
	if start<=0 or not shapes.has(start):
		return []
	var ids := [start]
	var visited := {start:true}
	var cursor := 0
	while cursor<ids.size():
		var id: int = ids[cursor]
		var current := get_part(id)
		cursor += 1
		for row in rows:
			if visited.has(row.id):
				continue
			if current.parent==row.id or row.parent==id or _touches(shapes[id],shapes[row.id]):
				visited[row.id] = true
				ids.append(row.id)
	return ids


static func _touches(a: Array,b: Array) -> bool:
	for left: AABB in a:
		for right: AABB in b:
			var span := left.end.min(right.end)-left.position.max(right.position)
			if span[span.min_axis_index()]<-.00001:
				continue
			if int(span.x>.00001)+int(span.y>.00001)+int(span.z>.00001)>=2:
				return true
	return false


# Manual selection and the server's group command still require every part
# to be reachable. They can include unrelated rows supplied by the caller.
func capture(ids: Array, feet: Vector3) -> Array:
	var selected := []
	var seen := {}
	for token in ids:
		if not token.is_valid_int() or int(token)<=0 or seen.has(int(token)):
			return []
		var row := get_part(int(token))
		if row.is_empty() or not _reachable([row],feet):
			return []
		seen[row.id] = true
		selected.append(row)
	return _extract(selected)


# The editor reads a snapshot of the connected grid from one reachable hit.
# Only the model chooses its members. The opposite wall can be out of reach.
func grid_draft(start: int,feet: Vector3) -> Dictionary:
	if start<=0 or not shapes.has(start):
		return {"error":"Наведите на деталь мастерской"}
	if not shapes[start].any(func(box):return near(box,feet)):
		return {"error":"Подойдите к выбранной детали на 8 м или ближе"}
	var selected := connected_ids(start).map(func(id):return get_part(id))
	var pieces := _extract(selected)
	if pieces.is_empty():
		return {"error":"Больше %d частей. Выберите узел через Shift+C"%Blueprint.LIMIT}
	if not Blueprint.fits(pieces):
		return {"error":"Грид больше %d м. Выберите часть через H → N"%(Blueprint.EXTENT/100)}
	return {"pieces":pieces}


# Extract a snapshot in the first selected part's frame, without removing the
# originals. Nested sections keep their primitive boundaries and group paths.
func _extract(selected: Array) -> Array:
	if selected.is_empty():
		return []
	var frame := Parts.pose(selected[0]).affine_inverse()
	var result := []
	for index in selected.size():
		var row: Dictionary = selected[index]
		var local := frame*Parts.pose(row)
		var solids := Parts.solids(row)
		for i in solids.size():
			var box: AABB = local*solids[i][0]
			var p := (box.position*100).round()
			var s := (box.size*100).round()
			var kind: String = solids[i][2] if solids[i].size()>2 else "box"
			var path := "g%d" % (index+1)
			if row.k=="section":
				var old_path: String = row.pieces[Parts.source_index(row,i)][8]
				if not old_path.is_empty():
					path = (path+"_"+old_path).left(24)
			var piece := [kind,int(p.x),int(p.y),int(p.z),int(s.x),int(s.y),int(s.z),solids[i][1],path]
			var axes: Basis = solids[i][3] if solids[i].size()>3 else Basis.IDENTITY
			Blueprint.Geo.orient(piece,local.basis*axes)
			Blueprint.Stock.assign(piece,solids[i][4] if solids[i].size()>4 else Blueprint.Stock.inferred(piece[7]))
			result.append(piece)
			if result.size()>Blueprint.LIMIT:
				return []
	return Blueprint.normalize(result)


func _library_command(who: String,args: Array,feet: Vector3) -> String:
	var title: String = args[1]
	if args[0]=="forget":
		return library.change(who,title,[],true)
	if args[0]!="use":
		var pieces := []
		if args[0]=="group":
			pieces = capture(args.slice(2),feet)
		else:
			for token in args.slice(2):
				pieces.append(Blueprint.decode(token))
		var reason := library.change(who,title,pieces)
		if reason!="":
			return reason
	var catalog := library.list_for(who)
	if not catalog.has(title):
		return "Нет такой заготовки"
	books[who] = [Blueprint.prototype(title,catalog[title])]
	return ""


func execute(who: String, expected: int, args: Array, feet: Vector3, players: Array) -> String:
	if expected!=revision:
		return "Состояние изменилось, повторите"
	if not valid(args):
		return "Некорректная команда"
	var before := {"rows":rows.duplicate(),"held":held.get(who,[]),"actor":who}
	match args[0]:
		"save","group","use","forget":
			return _library_command(who,args,feet)
		"room","cabin":
			var plan: Array = books.get(who,[])
			if plan.size()!=1 or plan[0].k!="section":
				return "Выберите секцию в библиотеке"
			var spec := {"x":int(args[1]),"z":int(args[2]),"t":int(args[3])}
			var group := Blueprint.perimeter(spec,plan[0],serial,int(args[4]),int(args[5]),args[0]=="cabin")
			if group.is_empty():
				return "Для пола и крыши нужна секция шириной 200 см и контур 2 × 2"
			var reason := check(group,feet,players)
			if reason!="":
				return reason
			rows.append_array(group)
			serial += group.size()
		"put":
			var template: Array = []
			if args[1] in ["held","copy"]:
				template = (held if args[1]=="held" else books).get(who,[])
				if template.is_empty():
					return "Сначала выберите сборку"
			var spec := {"k":args[1],"x":int(args[2]),"y":int(args[3]),"z":int(args[4]),"t":Parts.parse_turn(args[5]),"parent":int(args[6])}
			var group := expand(spec,serial,template,args[1]=="held")
			var reason := check(group,feet,players)
			if not reason.is_empty():
				return reason
			rows.append_array(group)
			if args[1]=="held":
				held.erase(who)
			else:
				serial += group.size()
		"take","remove","copy":
			var group := subtree(int(args[1]))
			if group.is_empty() or int(args[1])<=0:
				return "Выберите деталь"
			if not _reachable(group,feet):
				return "Подойдите ближе"
			if args[0]=="copy":
				books[who] = group
				return ""
			if args[0]=="take":
				if not held.get(who,[]).is_empty():
					return "Сначала установите снятый узел"
				held[who] = group
			elif group.size()>1:
				return "Есть крепления · X снимает узел целиком"
			for row in group:
				rows.erase(row)
		"undo":
			if undo.get("actor")!=who:
				return "Можно отменить только своё последнее действие"
			for old in undo.rows:
				if get_part(old.id).is_empty():
					if _lost_mount(old,Parts.boxes(old)):
						return "Здание изменилось, отмена недоступна"
					for box in Parts.boxes(old):
						if occupied(box,players) or occupied(box,SPAWNS) or not near(box,feet):
							return "Место занято или далеко"
			for current in rows:
				if not undo.rows.has(current) and not _reachable([current],feet):
					return "Подойдите ближе"
			rows = undo.rows
			held[who] = undo.held
			before = {}
	undo = before
	revision += 1
	rebuild()
	return ""


func seed_room() -> void:
	var add := func(kind: String,x: int,z: int,turn:=0,y:=0,parent:=0) -> int:
		var group := expand({"k":kind,"x":x,"y":y,"z":z,"t":turn,"parent":parent},serial)
		rows.append_array(group)
		serial += group.size()
		return group[0].id
	for x in [1000,1200,1400]:
		for z in [-400,-200]:
			add.call("floor",x,z)
		var back: int = add.call("window" if x!=1200 else "wall",x,-500)
		add.call("roof",x,-400,0,250,back)
	for z in [-400,-200]:
		add.call("wall",900,z,1)
		add.call("window",1500,z,3)
	add.call("door",1000,-100)
	add.call("half",1400,-100)
	var desk: int = add.call("table",1200,-440)
	add.call("light",1200,-445,0,90,desk)
	add.call("chair",1200,-343)
	add.call("rack",990,-458)
	add.call("crate",990,-458,0,12,serial)
	var cube: int = add.call("cube",1390,-370)
	add.call("cube",1390,-370,0,50,cube)
	rebuild()
