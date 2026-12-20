extends SceneTree
const Patch = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const Record = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
const DIR := "res://artifacts/living/"
const START := 20260912
const END := 120

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 and args[0] == "history":
		quit(0 if run(START, "history") else 1)
		return
	for k in 10:
		if not args.is_empty() and k % int(args[0]) != int(args[1]):
			continue
		for trial in ["control","drought","cut"]:
			if not run(START+k, trial):
				quit(1)
				return
		if k == 0:
			for trial in ["ancestor-off","ancestor-small","ancestor-structural","rare0","rare1","rare2","rare3","history"]:
				if not run(START+k,trial):
					quit(1)
					return
	print("LIVING_SERIES PASS")
	quit()

func run(seed_value: int, trial: String) -> bool:
	var m := Patch.new()
	var ancestor := trial.begins_with("ancestor")
	var rare := trial.begins_with("rare")
	var history := trial == "history"
	var s := m.create(seed_value, "ancestor" if ancestor else ("empty" if rare else "community"),
		trial.get_slice("-",1) if ancestor else ("off" if history or rare else "structural"))
	if rare:
		var line := int(trial.right(1))
		for i in Patch.START.size():
			m.found(s, Patch.START[i], line if i == 10 else (line + 1 + i % 3) % 4)
	var trace := []
	var reproduced := {}
	var generations := {}
	var last := {}
	var restored := -1
	var before := 0
	var before_mass := 0
	var cleared := 0
	var peak := 0
	var elapsed := 0
	for tick in range(1, (1300 if history else END) + 1):
		var action := ""
		if trial == "drought":
			action = "dry" if tick == 49 else ("rain" if tick == 64 else "")
		if trial == "cut" and tick == 49:
			action = "clear"
		s = m.step(s, false, action)
		if s.is_empty():
			push_error(m.error)
			return false
		elapsed += m.perf.us
		peak = maxi(peak,m.perf.us)
		var n := [0,0,0,0]
		var niches := [0,0,0,0]
		var recent := [0,0,0,0]
		var mass := 0
		var gen := 0
		var genotypes := {}
		for event in s.events:
			if event[0] == "cut":
				cleared += 1
		for p in s.plants:
			n[p.line] += 1
			niches[p.line] += int(p.cell % 8 >= 4)
			var row: Dictionary = s.history[p.id]
			gen = maxi(gen,row.generation)
			generations[row.generation] = true
			genotypes[p.g] = true
			mass += p.mass
			if row.parent >= 0 and p.seeds > 0:
				reproduced[p.id] = true
				recent[p.line] += 1
		var soil := Patch.F.totals(s.cells)
		if tick == 48:
			before = s.plants.size()
			before_mass = mass
		if trial in ["drought","cut"] and tick >= (64 if trial == "drought" else 50) and restored == -1 \
				and mass*10 >= before_mass*9 and s.plants.size()*10 >= before*9 and s.flows.launched > trace.back().seeds:
			restored = tick
		last = {"tick":tick, "lines":n, "east":niches, "breeders":recent,"genotypes":genotypes.size(),
			"generation":gen, "biomass":mass, "soil":soil, "bank":s.bank.size(), "reproduced":reproduced.size(),
			"seeds":s.flows.launched, "births":s.history.size(), "alive":s.plants.size()}
		trace.append(last)
		if history and tick % 100 == 0:
			print(tick," ",n," east ",niches," generation ",gen)
		if history and generations.has(32):
			break
	if not Record.valid(s) or (history and (not generations.has(32) or not generations.has(8) or not generations.has(9))):
		push_error("archive or generation " + trial + " " + str(last))
		return false
	var report := {"trial": trial, "seed":seed_value, "last":last, "trace":trace, "recovery_tick":restored,
		"cut":cleared, "peak_us":peak, "mean_us":elapsed/s.tick, "flows":s.flows,
		"digest":Record.checksum(var_to_bytes(s)).hex_encode()}
	var name := "%s%d" % [trial,seed_value]
	var file := FileAccess.open(DIR + name + ".json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report))
	file.close()
	print(name, " ", last.lines, " gen ",last.generation, " recovered ",restored," mean ",elapsed/s.tick)
	return true
