extends RefCounted

const Plant = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/plant.gd")
var writers := {}
var prepared := {}
var sealed := {}
var calls := 0
var spent_us := 0


func handle(m: Dictionary) -> Dictionary:
	var start := Time.get_ticks_usec()
	var response := _execute(m)
	calls += 1
	spent_us += Time.get_ticks_usec()-start
	response.merge({"us":spent_us,"calls":calls,"id":m.id,"epoch":m.epoch,"request":m.request,"op":m.op})
	return response


func _execute(m: Dictionary) -> Dictionary:
	var id: String = m.id
	var epoch: int = m.epoch
	if epoch <= sealed.get(id,0):
		return {"error":"fenced"}
	match m.op:
		"prepare":
			if writers.has(id) or epoch < prepared.get(id,{}).get("epoch",0):
				return {"error":"occupied"}
			prepared[id] = {"epoch":epoch,"state":m.state.duplicate(true)}
			return {"checksum":hash(prepared[id].state)}
		"revoke":
			if writers.has(id) and writers[id].epoch <= epoch:
				writers.erase(id)
			if prepared.has(id) and prepared[id].epoch <= epoch:
				prepared.erase(id)
			sealed[id] = epoch
			return {}
		"grant":
			if not prepared.has(id) or prepared[id].epoch != epoch or writers.has(id):
				return {"error":"no shadow"}
			writers[id] = prepared[id]
			prepared.erase(id)
			return {"checksum":hash(writers[id].state)}
		"step":
			if not writers.has(id) or writers[id].epoch != epoch:
				return {"error":"not writer"}
			var s: Dictionary = writers[id].state
			var result := Plant.run(id,s,m)
			if id == "shop" and not Plant.conserved(s):
				return {"error":"mass balance"}
			return {"state":s.duplicate(true),"result":result}
	return {"error":"operation"}
