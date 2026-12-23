extends "res://tests/research/fabric_planet/rubble_bench_test.gd"
## Auxiliary observations only. Their runtimes never enter the comparison.
func settle() -> Dictionary:
	var stats = await super.settle()
	var rows := []
	for b in scene.models:
		var rest := b.pile.rest
		rows.append({"id":b.material_id,"retired":rest.retired,"linked":rest.linked,
			"jitter":rest.jitter_retired,"reversals":rest.oscillations,"largest":rest.largest,
			"checked":b.pile.checked,"wakes":b.pile.wakes,"parked":b.debris.parked.size()})
	print("OBSERVE ",JSON.stringify({"floors":scene.floors,"shots":scene.shots,
		"deferred":scene.budget.deferred,"overruns":scene.budget.overrun_steps,
		"max_us":scene.budget.max_us,"rows":rows}))
	return stats
