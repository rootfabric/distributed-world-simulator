extends "earth_excavation.gd"
## A records its own edits and can deliver them directly to observers.
## B publishes the combined interest window. A delayed window cannot erase
## local edits still in flight. Cuts are additive, unlike the reset barrier.
var side := ""
var outside_count := 0
var overlay := {}
var window_count := 0


func start(path: String,role: String,key: String = Relief.DEFAULT) -> bool:
	side = role
	if path.is_empty() or not open(path+"-region-A" if role=="A" else path,key):
		return false
	outside_count = store.revision if side=="A" else store.projection.revision
	return true


func _open_pages(pages: Pages, key: String) -> bool:
	if not super._open_pages(pages,key):
		return false
	if side=="B":
		pages.projection = Pages.new()
		if not pages.projection.open(_path(key,_folder+"-region-A")):
			return false
		pages.revision += pages.projection.revision
		pages.pad_edited = pages.pad_edited or pages.projection.pad_edited
	return true


func switch_surface(key: String) -> String:
	var previous: String = map.relief.key
	var error := super.switch_surface(key)
	if error.is_empty() and previous!=key:
		overlay.clear()
		window_count = 0
		outside_count = store.projection.revision if side=="B" else store.revision
	return error


func join_frames() -> Array:
	var frames := super.join_frames()
	frames[0]["outside_count"] = outside_count
	return frames


func reset_terrain() -> bool:
	if not super.reset_terrain():
		return false
	window_count = 0
	outside_count = 0
	overlay.clear()
	return true


func dig(actor: String,row: Dictionary,pitch: float,serial: int) -> Dictionary:
	if _pending_revision>=0:
		return {"reject":"BUSY"}
	var packet := super.dig(actor,row,pitch,serial)
	if packet.get("mode")=="cut":
		packet["origin_region"] = side
		packet["surface"] = map.relief.key
		if side=="A":
			outside_count += 1
			packet["outside_count"] = outside_count
			overlay[outside_count] = packet
	return packet


func receive(packet: Dictionary) -> bool:
	var source: String = packet.get("origin_region","")
	var mode: String = packet.get("mode","")
	if mode=="begin":
		if packet.get("surface",Relief.DEFAULT)!=map.relief.key:
			overlay.clear()
		window_count = int(packet.get("outside_count",0))
		for n in overlay.keys():
			if n<=window_count:
				overlay.erase(n)
	elif mode=="end":
		# A writes only its own pages. Change its destination at the same
		# snapshot boundary as the terrain used by movement and physics.
		if side=="A" and _pending_revision>=0 and _incoming_surface!=map.relief.key:
			var candidate := Pages.new()
			if int(packet.get("revision",-1))!=_pending_revision or not _open_pages(candidate,_incoming_surface):
				return false
			store = candidate
		if not super.receive(packet):
			return false
		outside_count = window_count
		for n in overlay.keys():
			if not receive(overlay[n]):
				return false
		return true
	elif mode=="cut" and source!="":
		if packet.get("surface",map.relief.key)!=map.relief.key:
			return false
		var n := int(packet.get("outside_count",0))
		if source=="A":
			if n<=outside_count:
				return false
			if side!="B":
				overlay[n] = packet
			if _pending_revision>=0:
				return true
			if n!=outside_count+1:
				return false
		packet = packet.duplicate()
		packet["revision"] = revision+1
		if not super.receive(packet):
			return false
		if source=="A":
			outside_count = n
			if side=="B":
				store.revision += 1
				var xyz: Array = packet.chunk
				store._track_page(Vector3i(int(xyz[0]),int(xyz[1]),int(xyz[2])))
		return true
	return super.receive(packet)
