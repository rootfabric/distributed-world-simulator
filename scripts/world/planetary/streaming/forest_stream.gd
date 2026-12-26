extends RefCounted
## Low-priority, tree-only pages. No growth or placement decisions on the client.
const Authority = preload("surface_authority.gd")
const Worker = Authority.Worker
const KINDS = preload("earth_trunks.gd").KINDS
const RINGS := 30
var lanes := [Worker.new(),Worker.new()]
var offsets := []
var pages := {}
var pending := {}
var views := {}
var scope := ""
var turn := 0


func _init() -> void:
	var fill := []
	for r in range(RINGS+1):
		for x in range(-r,r+1):
			for y in range(-r,r+1):
				if maxi(absi(x),absi(y)) == r:
					var offset := Vector3i(0,x,y)
					# A first pass across the slopes, then close the gaps.
					if r <= 3 or (r <= 18 and posmod(x*7+y*11,13)==0):
						offsets.append(offset)
					else:
						fill.append(offset)
	offsets.append_array(fill)


func stop() -> void:
	for lane in lanes:
		lane.stop()


func observe(id: String, eye: Vector3, surface: Authority) -> void:
	if not eye.is_finite() or absf(eye.length()-surface.body.radius_m()) > 14000:
		views.erase(id)
		return
	if scope != surface.scope:
		stop()
		pending.clear()
		views.clear()
		pages.clear()
		scope = surface.scope
	var level := Worker.Plants.level(surface.body)
	var centre := Worker.Layers.Generator.address(eye,level)
	var old: Dictionary = views.get(id,{})
	if old.get("centre") == centre:
		return
	var sent: Dictionary = old.get("sent",{})
	for msg in old.get("queue",[]):
		sent.erase(msg.crowns)
	var up := eye.normalized()
	for key in sent.keys():
		if sent[key].distance_squared_to(up) > pow(3300.0/surface.body.radius_m(),2):
			sent.erase(key)
	views[id] = {"centre":centre,"level":level,"sent":sent,"cursor":0,"warm":0,"queue":[],"up":up}


func _pack(key: Vector4i, origin: Vector3, trunks: Dictionary) -> Dictionary:
	var ids := PackedInt32Array()
	var poses := PackedFloat32Array()
	for id in trunks:
		var row: Array = trunks[id]
		var pose: Transform3D = row[2]
		ids.append_array(PackedInt32Array([id.x,id.y,KINDS.find(row[0])]))
		for v in [pose.basis.x,pose.basis.y,pose.basis.z,pose.origin-origin]:
			poses.append_array(PackedFloat32Array([v.x,v.y,v.z]))
	return {"crowns":key,"scope":scope,"origin":origin,"ids":ids,"poses":poses}


func tick(surface: Authority) -> void:
	for lane in lanes:
		if lane.collect():
			var waiting: Array = pending.get(lane.key,[])
			pending.erase(lane.key)
			if lane.scope == scope and not lane.result.is_empty():
				var data: Dictionary = bytes_to_var(lane.result.bytes).data
				pages[lane.key] = _pack(lane.key,data.origin,data.trunks)
				for id in waiting:
					var watcher: Dictionary = views.get(id,{})
					if watcher.is_empty() or watcher.sent.has(lane.key):
						continue
					var up: Vector3 = data.origin.normalized()
					if watcher.up.distance_to(up)*surface.body.radius_m() < 2800:
						watcher.sent[lane.key] = up
						if not pages[lane.key].ids.is_empty():
							watcher.queue.append(pages[lane.key])
	if views.is_empty() or scope != surface.scope:
		return
	# Cached pages must not wait for a miss closer to the camera.
	for view in views.values():
		for i in 128:
			if view.warm >= offsets.size() or view.queue.size() >= 32:
				break
			var cell := Authority.fold_page(view.centre+offsets[view.warm],view.level)
			view.warm += 1
			var key := Vector4i(cell.x,cell.y,cell.z,Worker.CROWNS)
			if view.sent.has(key) or not pages.has(key):
				continue
			var up: Vector3 = pages[key].origin.normalized()
			if up.distance_to(view.up)*surface.body.radius_m() > 2550:
				continue
			view.sent[key] = up
			if not pages[key].ids.is_empty():
				view.queue.append(pages[key])
	for lane in lanes:
		if lane.task >= 0:
			continue
		turn = (turn+1)%views.size()
		var viewer: String = views.keys()[turn]
		var view: Dictionary = views[viewer]
		for i in 24:
			if view.cursor == offsets.size() or view.queue.size() >= 16:
				break
			var cell := Authority.fold_page(view.centre+offsets[view.cursor],view.level)
			view.cursor += 1
			var key := Vector4i(cell.x,cell.y,cell.z,Worker.CROWNS)
			if view.sent.has(key):
				continue
			var up := Worker.Layers.Generator.center(cell,view.level)
			if up == Vector3.ZERO or up.distance_to(view.up)*surface.body.radius_m() > 2550:
				continue
			if up.distance_to(Worker.Chart.direction(0,-60))*Worker.Chart.RADIUS < 2080:
				continue
			var near_key := Vector4i(cell.x,cell.y,cell.z,Worker.GROVE)
			var entry: Dictionary = surface._cache.get(near_key,{})
			if not entry.is_empty() and not pages.has(key):
				pages[key] = _pack(key,entry.origin,entry.trunks)
			if pages.has(key):
				view.sent[key] = up
				if not pages[key].ids.is_empty():
					view.queue.append(pages[key])
			elif pending.has(key):
				if not pending[key].has(viewer):
					pending[key].append(viewer)
			else:
				pending[key] = [viewer]
				lane.start(key,scope,surface._profile,surface._edits,surface._directory)
				break
	while pages.size() > 8192:
		pages.erase(pages.keys()[0])


func pull(id: String) -> Dictionary:
	var view: Dictionary = views.get(id,{})
	if view.is_empty() or view.queue.is_empty():
		return {}
	return view.queue.pop_front()
