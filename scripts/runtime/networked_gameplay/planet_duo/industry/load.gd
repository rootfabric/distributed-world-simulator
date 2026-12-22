extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

const Campus = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/campus.gd")
var space := Campus.new()
var pages := {}
var scans := {}
var store: FileAccess
var census_ready := false
var left := {}
var peak := 0
var summaries := {}
var folder := OS.get_environment("DWS_DUO_OUT")


func _initialize() -> void:
	servers = ["A","B","C","D","E","F"]
	super._initialize()


func _configure() -> bool:
	if space.nodes.size() != 1103: return false
	if role == "gateway":
		router.space = space
	else:
		worker.space = space
		store = FileAccess.open(folder.path_join("stock.bin"),FileAccess.READ)
		if store == null or store.get_length() != 8000000: return false
	return true


func _spawn_position(p: String) -> Vector2:
	return Vector2((int(p.substr(1))-1)*32+3,-2)


func _worker(m: Dictionary) -> void:
	super._worker(m)
	if failed: return
	var p: String = m.p
	if not worker.slots.has(p) or worker.slots[p].phase != "active":
		if pages.erase(p): print("COLD ",p)
		return
	var s: Dictionary = worker.slots[p].state
	if not s.domain.begins_with("room/"):
		if pages.erase(p): print("COLD ",p)
		return
	if not pages.has(p) or pages[p].id != s.domain:
		var index := int(s.domain.get_file())
		store.seek(8000*index)
		var data := store.get_buffer(8000).to_int64_array()
		if data.size()!=1000: return fail("page bounds")
		var total := 0
		for i in 1000:
			if data[i] != (index*1000+i+1): return fail("item identity")
			total += data[i]
		pages[p] = {"id":s.domain,"items":data}
		peak = maxi(peak,pages.size())
		print("PAGE ",p," ",index," ",total," ",pages.size())
	var offset := clampi(int(s.local_pos.z*250),0,999)
	# Expose one shelf handle at the current height in the bay, not the page.
	responses.back().scan = pages[p].items[offset]


func _gateway(peer: String, m: Dictionary) -> void:
	var source: String = identities.get(peer,"")
	if source in servers:
		for ack in m.get("batch",[]):
			if ack.has("scan"):
				scans[ack.p] = ack.scan
			elif ack.event in ["activate","spawn"]: scans.erase(ack.p)
		if m.has("resident"):
			if m.get("version",-1)!=router.layout: return
			summaries[source] = {"resident":m.resident,"peak":m.peak}
			return
	super._gateway(peer,m)


func _receive(peer: String, m: Dictionary) -> void:
	if role in servers and m.has("heartbeat"):
		send_to("gateway",{"resident":pages.size(),"peak":peak,"version":m.get("version",-1)})
		return
	super._receive(peer,m)


func _advance(_now: int) -> void:
	var tenants := 0
	for p in router.published:
		var s: Dictionary = router.published[p]
		if s.domain.begins_with("room/"):
			tenants += 1
		if s.pos.y >= 41.5: left[p] = true
	if router.layout == 0 and tenants >= 32:
		router.layout = 1
		print("SPLIT ",tenants)
	if router.layout == 1 and left.size() == 100:
		router.layout = 2
		summaries.clear()
		print("MERGE ",left.size())
	if router.ticks % 12 == 0:
		for region in servers: send_to(region,{"heartbeat":router.ticks,"version":router.layout})
	var ready_to_close: bool = router.layout == 2 and summaries.size()==6 and summaries.values().all(func(info): return info.resident == 0)
	if not census_ready and (router.ticks % 12 == 0 or ready_to_close):
		var file := FileAccess.open(folder.path_join("world.json"),FileAccess.WRITE)
		if file:
			file.store_string(JSON.stringify({"tick":router.ticks,"load":true,"buildings":100,
				"rooms":1000,"players":players.size(),"active":tenants,"servers":summaries,
				"layout":router.layout,"completed":left.size()}))
			file.close()
			census_ready = ready_to_close


func _publish() -> void:
	for i in players.size():
		if (router.ticks+i)%4: continue
		var p: String = players[i]
		var own: Dictionary = router.published[p].duplicate()
		own.scan = scans.get(p,0)
		own.drained = census_ready
		send_visible(p,own,{})
