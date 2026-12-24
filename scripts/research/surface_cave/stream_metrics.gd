extends RefCounted
## Measure wall time between rendered frames, without averaging stalls away.
var rows := {}
var route := ""
var results := {}
var highest := 0
var peak_bodies := 0
var peak_contact := 0
var peak_nodes := 0
var started := 0
var last := 0
var first_detail := -1
var first_body := -1
var first_upload := 0
var first_eviction := 0
var gap_frames := 0
var max_cpu := 0
var previous_phase := ""
var previous_morph := false


func begin(label: String, tree) -> void:
	route = label
	started = Time.get_ticks_usec()
	last = started
	first_upload = tree.published
	first_eviction = tree.evicted
	tree.max_upload_us = 0
	tree.max_collider_us = 0
	tree.max_blend_step = 0


func measure(tree, phase: String, work_us: int) -> void:
	var now := Time.get_ticks_usec()
	var ms := float(now-last)*.001
	last = now
	if previous_phase!="":
		for bucket in ["all",previous_phase]:
			if not rows.has(bucket): rows[bucket] = []
			rows[bucket].append(ms)
		if previous_morph:
			if not rows.has("morph"): rows.morph = []
			rows.morph.append(ms)
	previous_phase = phase
	previous_morph = tree.morphing>0
	max_cpu = maxi(max_cpu,work_us)
	if not tree.ready_world or tree.coverage!=6.0:
		gap_frames += 1
	highest = maxi(highest,tree.depth)
	peak_nodes = maxi(peak_nodes,tree.tiles.size())
	peak_bodies = maxi(peak_bodies,tree.active)
	peak_contact = maxi(peak_contact,tree.contacts)
	if tree.detailed>0 and first_detail<0:
		first_detail = now-started
	if tree.active>0 and first_body<0:
		first_body = now-started


func finish(tree) -> Dictionary:
	for phase in rows:
		var values: Array = rows[phase]
		values.sort()
		var n := values.size()
		var slow := 0
		var elapsed := 0.0
		for ms in values:
			if ms>33.333: slow += 1
			elapsed += ms
		results[phase] = {"frames":n,"fps":snappedf(1000*n/elapsed,.1),
			"p50_ms":values[n/2],"p95_ms":values[ceili(n*.95)-1],"p99_ms":values[ceili(n*.99)-1],
			"max_ms":values.back(),"over33":slow}
	results.merge({"route":route,"deepest":highest,"detail_us":first_detail,"body_us":first_body,
		"visible_bodies":peak_bodies,"contacts":peak_contact,"peak_tiles":peak_nodes,
		"new_tiles":tree.published-first_upload,"evicted":tree.evicted-first_eviction,
		"max_upload_us":tree.max_upload_us,"max_collider_us":tree.max_collider_us,
		"max_cpu_us":max_cpu,"uncovered_frames":gap_frames,"max_mix_step":tree.max_blend_step})
	print("STREAM_REPORT ",JSON.stringify(results))
	return results
