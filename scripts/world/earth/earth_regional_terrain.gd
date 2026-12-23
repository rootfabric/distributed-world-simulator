extends "earth_excavation.gd"
## A records its own edits and can deliver them directly to observers.
## B publishes the combined interest window. A delayed window cannot erase
## local edits still in flight. Cuts are additive, unlike the reset barrier.
var side := ""
var outside_count := 0
var overlay := {}
var window_count := 0


func start(path: String,role: String) -> bool:
	side = role
	if path.is_empty():
		return false
	var exterior := path+"-region-A"
	if role=="A":
		if not open(exterior):
			return false
		outside_count = store.revision
		return true
	if not open(path):
		return false
	store.projection = Pages.new()
	if not store.projection.open(exterior):
		return false
	outside_count = store.projection.revision
	store.revision += outside_count
	revision = store.revision
	return true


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
		if side=="A":
			outside_count += 1
			packet["outside_count"] = outside_count
			overlay[outside_count] = packet
	return packet


func receive(packet: Dictionary) -> bool:
	var source: String = packet.get("origin_region","")
	var mode: String = packet.get("mode","")
	if mode=="begin":
		window_count = int(packet.get("outside_count",0))
		for n in overlay.keys():
			if n<=window_count:
				overlay.erase(n)
	elif mode=="end":
		if not super.receive(packet):
			return false
		outside_count = window_count
		for n in overlay.keys():
			if not receive(overlay[n]):
				return false
		return true
	elif mode=="cut" and source!="":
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
		return true
	return super.receive(packet)
