extends RefCounted

const Parts = preload("parts.gd")
const Blueprint = Parts.Blueprint
const WORLD_BYTES := 4*1024*1024
var library := Blueprint.new()
var surfaces := preload("building_surfaces.gd").new()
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
var grid_serial := 0
var books := {}
var held := {}
var undo := {}
var shapes := {}
var envelopes := {}
var world_bytes := 0


func rebuild() -> void:
	world_bytes = JSON.stringify(rows).to_utf8_buffer().size()
	shapes.clear()
	envelopes.clear()
	for row in rows:
		var boxes := Parts.boxes(row)
		shapes[row.id] = boxes
		if not boxes.is_empty():
			var bounds: AABB = boxes[0]
			for box in boxes:
				bounds = bounds.merge(box)
			envelopes[row.id] = bounds


func load_frame(frame: Dictionary) -> void:
	surfaces.set_retired(frame.get("retired",[]))
	rows = frame.rows
	revision = frame.rev
	serial = frame.serial
	grid_serial = frame.get("grid_serial",0)
	rebuild()


func snapshot() -> Dictionary:
	return {"rev":revision,"serial":serial,"grid_serial":grid_serial,"rows":rows.duplicate(true),"retired":surfaces.retired.duplicate()}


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
		var moved: Dictionary = old.duplicate()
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
		if parent in surfaces.retired or not surfaces.sites.has(parent):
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
			if row.k=="section" and row.pieces[source][0] in Parts.Geo.PITCHED:
				var p: Array = row.pieces[source]
				hit = Parts.Geo.panel_hit(p[0],box,Parts.rotation(row.t)*Parts.Geo.orientation(p),origin,direction)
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
# Rebuild the physical projection and split broken mounts in one revision.
func impact(hit: Dictionary,joules: float,players := []) -> Dictionary:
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
	_split_support(row,Parts.boxes(row),players)
	undo.clear()
	revision += 1
	rebuild()
	return {"row":row.id,"piece":hit.index+1,"stage":state.stage,"material":state.material,"work":state.work}


# Rows are parent-first. Bucket 0 represents the original shared foundation
# (including multi-root room plans). Only explicit mounting edges can break.
func _split_support(row: Dictionary,surviving: Array,players: Array) -> void:
	var roots := {}
	var groups := {}
	var kept := []
	var obstacles := shapes.duplicate()
	obstacles.erase(row.id)
	if not surviving.is_empty():
		obstacles[row.id] = surviving
	for old in rows:
		if old.id==row.id and surviving.is_empty():
			continue
		if old.get("grid_id")!=row.get("grid_id"):
			kept.append(old)
			continue
		var part: Dictionary = row if old.id==row.id else old.duplicate()
		var cut: bool = part.parent==row.id and not attached(shapes[part.id],row.id,surviving)
		if part.id==row.id and part.parent!=0:
			cut = not attached(surviving,part.parent,shapes.get(part.parent,[]))
		if cut:
			part.parent = 0
		var root: int = part.id if cut else roots.get(part.parent,0)
		roots[part.id] = root
		if not groups.has(root):
			groups[root] = []
		groups[root].append(part)
		kept.append(part)
	rows = kept
	if groups.size()>1:
		_redistribute_ids(groups)
	var heights := {}
	for root in groups:
		if root==0:
			continue
		var bottom := INF
		for part in groups[root]:
			for box: AABB in obstacles[part.id]:
				bottom = minf(bottom,box.position.y)
		if bottom>.00999:
			heights[root] = bottom
	var falling := heights.keys()
	falling.sort_custom(func(a,b):return heights[a]<heights[b] or (heights[a]==heights[b] and a<b))
	for root in falling:
		_settle(groups[root],obstacles,players)


func _redistribute_ids(groups: Dictionary) -> void:
	var winner := -1
	var count := 0
	var mass := 0
	var first := 0
	for root in groups:
		var weight := 0
		var lowest: int = groups[root][0].id
		for part in groups[root]:
			lowest = mini(lowest,part.id)
			for item in Parts.solids(part):
				var stock: String = item[4] if item.size()>4 else Blueprint.Stock.inferred(item[1])
				var material := Blueprint.Stock.IDS.find(stock)
				weight += roundi(item[0].get_volume()*Blueprint.Stock.DENSITY[material]*1000)
		var size: int = groups[root].size()
		if size>count or (size==count and (weight>mass or (weight==mass and lowest<first))):
			winner = root
			count = size
			mass = weight
			first = lowest
	for root in groups:
		if root!=winner:
			grid_serial += 1
			for part in groups[root]:
				part.grid_id = grid_serial


# Translate a detached assembly rigidly in whole centimetres. A blocked
# sweep leaves the assembly in place rather than clipping a player or site.
func _settle(group: Array,obstacles: Dictionary,players: Array) -> void:
	var moving := {}
	var drop := INF
	for part in group:
		moving[part.id] = obstacles[part.id]
		obstacles.erase(part.id)
	for boxes in moving.values():
		for box: AABB in boxes:
			drop = minf(drop,box.position.y)
			if drop<.00999:
				break
			var sweep := box.expand(box.position-Vector3.UP*drop)
			for fixed in obstacles.values():
				for support: AABB in fixed:
					if support.end.y<=box.position.y+.00001 and sweep.grow(-.00001).intersects(support):
						drop = minf(drop,box.position.y-support.end.y)
	var cm := maxi(0,floori(drop*100+.0001))
	if cm>0:
		for boxes in moving.values():
			for box: AABB in boxes:
				var sweep := box.expand(box.position-Vector3.UP*cm*.01)
				if occupied(sweep,players) or occupied(sweep,SPAWNS) or surfaces.blocked(sweep):
					cm = 0
					break
	for part in group:
		part.y -= cm
		obstacles[part.id] = Parts.boxes(part)


# Retain islands with a path to ground or to the original mounting face.
# A broken stem cannot hold a floating top inside a single saved section.
func _detach_fragments(row: Dictionary) -> void:
	var boxes := Parts.boxes(row)
	var supported := []
	var loose := {}
	var imported := {}
	for i in boxes.size():
		var source := Parts.source_index(row,i)
		if row.k=="section" and row.pieces[source][8].contains("earth_"):
			imported[i] = true
		var box: AABB = boxes[i]
		if (row.parent==0 and box.position.y<.001) or (row.parent!=0 and attached([box],row.parent,shapes.get(row.parent,[]))):
			supported.append(i)
		else:
			loose[i] = source
	var cursor := 0
	while cursor<supported.size() and not loose.is_empty():
		var index: int = supported[cursor]
		cursor += 1
		for i in loose.keys():
			var seam := .02001 if imported.has(index) and imported.has(i) else .00001
			if _touches([boxes[index]],[boxes[i]],seam):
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


func check(group: Array, feet: Vector3, players: Array, replacing := 0) -> String:
	if group.is_empty():
		return "Выберите заготовку"
	if JSON.stringify(group).to_utf8_buffer().size()+world_bytes>WORLD_BYTES:
		return "Слишком много данных в сцене мастерской"
	var added := {}
	for row in group:
		var boxes := Parts.boxes(row)
		var free: bool = row.parent==0
		var supported: bool = free and row.k!="roof" and boxes.any(func(box):return absf(box.position.y)<.001)
		var module: bool = row.k=="section"
		if module:
			if not boxes.any(func(box):return near(box,feet)):
				return "Подойдите к модулю ближе"
			var pivot := Vector3(row.x,0,row.z)*.01
			if pivot.x<MIN_X or pivot.x>MAX_X or pivot.z<MIN_Z or pivot.z>MAX_Z:
				if not surfaces.contains(AABB(pivot,Vector3.ONE*.001)):
					return "Граница мастерской"
		var ground_tile: bool = row.k=="floor" and free and row.t<4 and row.y==0
		supported = supported or ground_tile
		var base: Array = added.get(row.parent,shapes.get(row.parent,[]))
		for box: AABB in boxes:
			var outside := box.position.x<MIN_X-.001 or box.end.x>MAX_X+.001 or box.position.z<MIN_Z-.001 or box.end.z>MAX_Z+.001 or (not module and box.end.y>7.5)
			if (not module and outside and not surfaces.contains(box)) or box.position.y<(-.081 if ground_tile else -.001):
				return "Граница мастерской"
			if not module and not near(box,feet):
				return "Подойдите ближе"
			if occupied(box,players) or occupied(box,SPAWNS):
				return "Здесь стоит игрок"
			if row.k=="section":
				for prior in added.values():
					for other in prior:
						if box.grow(-.0005).intersects(other):
							return "Секции пересекаются"
			if surfaces.blocked(box,replacing):
				return "Место занято зданием"
			for existing in rows:
				if existing.id==replacing or not envelopes.has(existing.id) or not envelopes[existing.id].intersects(box):
					continue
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


func _reachable(group: Array, feet: Vector3, allow_module := false) -> bool:
	for row in group:
		if allow_module and row.k=="section" and shapes[row.id].any(func(box):return near(box,feet)):
			continue
		for box in shapes[row.id]:
			if not near(box,feet):
				return false
	return true


static func valid_grid_name(value) -> bool:
	if not value is String or value.length() > 48 or value.strip_edges().is_empty():
		return false
	for i in value.length():
		var c: int = value.unicode_at(i)
		if c < 32 or (c >= 127 and c <= 159) or (c >= 0x2028 and c <= 0x202e) or (c >= 0x2066 and c <= 0x2069):
			return false
	return true


static func valid(args: Array) -> bool:
	if args.is_empty() or JSON.stringify(args).to_utf8_buffer().size()>Blueprint.EDIT_BYTES:
		return false
	for value in args:
		if not value is String or value.length()>Blueprint.MAX_TOKEN:
			return false
	if args[0] in ["grid_name","grid_enabled"]:
		if args.size()!=3 or not args[1].is_valid_int() or int(args[1])<=0:
			return false
		return valid_grid_name(args[2]) if args[0]=="grid_name" else args[2] in ["true","false"]
	if args[0]=="replace":
		return args.size()>=5 and Blueprint.name_ok(args[1]) and args[2].is_valid_int() and args[3].length()==64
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
		return args[0] in ["copy","take","remove","cut"] and args[1].is_valid_int()
	if args.size()!=7 or args[0]!="put" or not (Parts.LABELS.has(args[1]) or args[1] in ["copy","held"]):
		return false
	for i in [2,3,4,6]:
		if args[i].length()>8 or not args[i].is_valid_int():
			return false
	# Negative parents are dereferenced only against the authoritative site map.
	return Parts.parse_turn(args[5])>=0


# Only the server assigns these fields. A copied template never keeps the
# original grid's identity. A move of an entire assembly does.
func _assign_grid(group: Array, who: String, parent := 0) -> void:
	var base := get_part(parent) if parent>0 else {}
	if base.is_empty():
		grid_serial += 1
	for row in group:
		_inherit_grid(row,base,who)


func _inherit_grid(row: Dictionary, base: Dictionary, who: String) -> void:
	row["grid_id"] = base.get("grid_id",grid_serial)
	row["grid_owner"] = base.get("grid_owner",who)
	for field in ["grid_name","grid_enabled"]:
		if base.has(field):
			row[field] = base[field]
		else:
			row.erase(field)


func grid_info(id: int) -> Dictionary:
	var row := get_part(id)
	if row.is_empty():
		return {}
	var members := connected_ids(id)
	return {"id":"earth/workshop/%d"%row.get("grid_id",members.min()),
		"grid_name":row.get("grid_name",""),"enabled":row.get("grid_enabled",true),
		"owner":row.get("grid_owner",""),"revision":revision,"members":members}


func can_edit(id: int, who: String) -> bool:
	var owner: String = get_part(id).get("grid_owner","")
	return owner.is_empty() or owner==who


func connected_ids(start: int) -> Array:
	if start<=0 or not shapes.has(start):
		return []
	var selected := get_part(start)
	if selected.has("grid_id"):
		var members := [start]
		for row in rows:
			if row.id!=start and row.get("grid_id")==selected.grid_id:
				members.append(row.id)
		return members
	# Legacy untagged drafts have no server identity. Keep their geometric
	# selection only for preview/import, never for a tagged assembly.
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


static func _touches(a: Array,b: Array,tolerance := .00001) -> bool:
	for left: AABB in a:
		for right: AABB in b:
			var span := left.end.min(right.end)-left.position.max(right.position)
			if span[span.min_axis_index()] < -tolerance:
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
	if start<0:
		if not surfaces.sites.has(start) or not surfaces.sites[start].boxes.any(func(box):return near(box,feet)):
			return {"error":"Подойдите к стене здания на 8 м или ближе"}
		return surfaces.draft(start)
	if start==0 or not shapes.has(start):
		return {"error":"Наведите на деталь мастерской"}
	if not shapes[start].any(func(box):return near(box,feet)):
		return {"error":"Подойдите к выбранной детали на 8 м или ближе"}
	var selected := connected_ids(start).map(func(id):return get_part(id))
	var pieces := _extract(selected)
	if pieces.is_empty():
		return {"error":"Нет доступных частей"}
	if not Blueprint.fits(pieces):
		return {"error":"Координаты вне диапазона"}
	var result := {"pieces":pieces}
	var row := get_part(start)
	if selected.size()==1 and row.k=="section" and row.parent==0:
		result["site"] = start
		result["stamp"] = _row_stamp(start)
	return result


func _row_stamp(id: int) -> String:
	return ("%d/%d"%[revision,id]).sha256_text()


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
				if selected.size()==1:
					path = old_path
				elif not old_path.is_empty():
					path = Blueprint.subgroup(path,old_path)
			var piece := [kind,int(p.x),int(p.y),int(p.z),int(s.x),int(s.y),int(s.z),solids[i][1],path]
			var axes: Basis = solids[i][3] if solids[i].size()>3 else Basis.IDENTITY
			Blueprint.Geo.orient(piece,local.basis*axes)
			Blueprint.Stock.assign(piece,solids[i][4] if solids[i].size()>4 else Blueprint.Stock.inferred(piece[7]))
			result.append(piece)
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


# Commit a replacement only after placement, support and durable library
# checks have succeeded. The origin and orientation come from the server.
func _replace_module(who: String,args: Array,feet: Vector3,players: Array) -> String:
	var id := int(args[2])
	var source := grid_draft(id,feet)
	if source.has("error"):
		return source.error
	if not source.has("stamp") or source.stamp!=args[3]:
		return "Постройка изменилась. Скопируйте её снова"
	if id<0 and not surfaces.settled(id):
		return "Дождитесь остановки разрушения"
	var pieces := []
	for token in args.slice(4):
		pieces.append(Blueprint.decode(token))
	var reason := Blueprint.validate(pieces)
	if reason!="":
		return reason
	var title: String = args[1]
	var row := Blueprint.prototype(title,pieces)
	var dims := Blueprint.size_cm(row.pieces)
	var low := Vector3(pieces[0][1]-row.pieces[0][1],0,pieces[0][3]-row.pieces[0][3])
	var pivot := low+Vector3(floori(dims.x*.5),0,floori(dims.z*.5))
	var at: Vector3
	if id<0:
		var site: Dictionary = surfaces.sites[id]
		at = (site.extent.position*100).round()+pivot
		row.id = serial+1
	else:
		var old := get_part(id)
		var size := Blueprint.size_cm(old.pieces)
		row.id = id
		row.t = old.t
		at = Vector3(old.x,old.y,old.z)+Parts.rotation(old.t)*(pivot-Vector3(floori(size.x*.5),0,floori(size.z*.5)))
	row.x = roundi(at.x)
	row.y = roundi(at.y)
	row.z = roundi(at.z)
	reason = check([row],feet,players,id)
	if reason!="":
		return reason
	var boxes := Parts.boxes(row)
	var next := [row]
	for existing in rows:
		if existing.id==id:
			continue
		if existing.parent==id:
			if not attached(shapes[existing.id],row.id,boxes):
				return "Снимите крепление №%d с изменяемой стены"%existing.id
			existing = existing.duplicate()
			existing.parent = row.id
		next.append(existing)
	reason = library.change(who,title,pieces)
	if reason!="":
		return reason
	books[who] = [Blueprint.prototype(title,pieces)]
	if id<0:
		_assign_grid([row],who)
		_rebind_site(next,row,who)
		serial += 1
		surfaces.set_retired(surfaces.retired+[id])
	else:
		_assign_grid([row],who,id)
	rows = next
	return ""


func _rebind_site(next: Array, row: Dictionary, who: String) -> void:
	# Rows are parent-first. Copy before rebinding to preserve undo.
	var rebound := {row.id:true}
	for index in range(1,next.size()):
		var member: Dictionary = next[index]
		if rebound.has(member.parent):
			rebound[member.id] = true
			next[index] = member.duplicate()
			_inherit_grid(next[index],row,who)


func execute(who: String, expected: int, args: Array, feet: Vector3, players: Array) -> String:
	if expected!=revision:
		return "Состояние изменилось, повторите"
	if not valid(args):
		return "Некорректная команда"
	var target := 0
	match args[0]:
		"put": target = int(args[6])
		"take","remove","cut","grid_name","grid_enabled": target = int(args[1])
		"replace":
			target = int(args[2])
			if target<0:
				for row in rows:
					if row.parent==target and not can_edit(row.id,who):
						return "На здании есть чужое крепление"
	if not can_edit(target,who):
		return "Изменять эту конструкцию может только владелец"
	var before := {"rows":rows.duplicate(),"held":held.get(who,[]),"actor":who,"retired":surfaces.retired.duplicate()}
	match args[0]:
		"grid_name","grid_enabled":
			var members := connected_ids(target)
			if members.is_empty() or not shapes[target].any(func(box): return near(box,feet)):
				return "Подойдите к конструкции"
			# Replace rows so undo and the previous renderer frame stay immutable.
			for i in rows.size():
				if rows[i].id in members:
					rows[i] = rows[i].duplicate()
					if args[0]=="grid_name":
						rows[i]["grid_name"] = args[2].strip_edges()
					else:
						rows[i]["grid_enabled"] = args[2]=="true"
		"replace":
			var reason := _replace_module(who,args,feet,players)
			if reason!="":
				return reason
			before["replaced"] = int(args[2])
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
			_assign_grid(group,who)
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
			if args[1]!="held" or spec.parent>0:
				_assign_grid(group,who,spec.parent)
			rows.append_array(group)
			if args[1]=="held":
				held.erase(who)
			else:
				serial += group.size()
		"cut":
			var support := get_part(target)
			if support.is_empty() or target<=0:
				return "Выберите опору"
			if not _reachable([support],feet,true):
				return "Подойдите ближе"
			_split_support(support,[],players)
		"take","remove","copy":
			var group := subtree(int(args[1]))
			if group.is_empty() or int(args[1])<=0:
				return "Выберите деталь"
			if not _reachable(group,feet,true):
				return "Подойдите ближе"
			if args[0]=="copy":
				books[who] = group
				return ""
			if args[0]=="take":
				if not held.get(who,[]).is_empty():
					return "Сначала установите снятый узел"
				if group.size()!=connected_ids(group[0].id).size():
					var detached := group.duplicate(true)
					_assign_grid(detached,who)
					held[who] = detached
				else:
					held[who] = group
			elif group.size()>1:
				return "Есть крепления · X снимает узел целиком"
			for row in group:
				rows.erase(row)
		"undo":
			if undo.get("actor")!=who:
				return "Можно отменить только своё последнее действие"
			var replaced: int = undo.get("replaced",0)
			if replaced<0:
				var site: Dictionary = surfaces.sites[replaced]
				for box in site.boxes+site.tilted+surfaces.buildings.workshop_rubble(replaced):
					if occupied(box,players) or occupied(box,SPAWNS):
						return "Место занято игроком"
			for old in undo.rows:
				var current := get_part(old.id)
				if old.id==replaced or current.is_empty() or old.y!=current.y:
					if _lost_mount(old,Parts.boxes(old)):
						return "Здание изменилось, отмена недоступна"
					var boxes := Parts.boxes(old)
					if old.k=="section" and not boxes.any(func(box):return near(box,feet)):
						return "Подойдите к модулю ближе"
					for box in boxes:
						if occupied(box,players) or occupied(box,SPAWNS) or (old.k!="section" and not near(box,feet)):
							return "Место занято или далеко"
			for current in rows:
				# Mounts transferred to the new module return to the old site.
				if replaced<0 and current.parent==serial:
					continue
				if not undo.rows.has(current) and not _reachable([current],feet,true):
					return "Подойдите ближе"
			surfaces.set_retired(undo.retired)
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
	_assign_grid(rows,"")
	rebuild()
