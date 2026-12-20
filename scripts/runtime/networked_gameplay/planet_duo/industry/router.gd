extends "res://scripts/runtime/networked_gameplay/planet_duo/gateway.gd"

# Reconstruct only the worker's last acknowledged slot and replay the single
# unacknowledged RPC. The existing SM1 coordinator remains in charge of pivots.
func _request(p: String, dest: String, op: String, body: Dictionary) -> void:
	super._request(p,dest,op,body)
	routes[p].retry = body.duplicate(true)


func recovery(region: String) -> Dictionary:
	var slots := {}
	var batch := []
	for p in routes:
		var r: Dictionary = routes[p]
		if r.owner == region and r.wait not in ["activate","spawn"]:
			slots[p] = {"phase":"frozen" if r.wait in ["retire","warm"] else "active","state":r.state}
		if r.get("target") == region and r.wait in ["retire","activate"]:
			slots[p] = {"phase":"shadow","state":r.state}
		if r.wait != "" and r.dest == region:
			batch.append(r.retry)
	return {"recover":slots,"batch":batch}
