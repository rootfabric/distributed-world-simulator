extends SceneTree
const Patch = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const Record = preload("res://scripts/research/ecology/v2/living_patch/record.gd")

func _init():
	var model := Patch.new()
	var serial := Patch.new()
	var s := model.create(20260912,"community","structural",{"grove":true,"side":16})
	var peak := 0
	var bank := 0
	for t in range(1,101):
		var prev := s
		var action := "clear" if t==72 else ""
		s = model.step(prev,true,action)
		if s.is_empty() or model.perf.allocations!=1 or Patch.totals(s)!=s.initial:
			push_error("Step %d " % t + model.error)
			quit(1)
			return
		if t in [1,44,72,100]:
			var restored := Record.decode(Record.encode(prev))
			if restored!=prev:
				quit(1)
				return
			restored.plants.reverse()
			restored.bank.reverse()
			if serial.step(restored,false,action)!=s:
				quit(1)
				return
			print(t," plants ",s.plants.size()," bank ",s.bank.size()," groups ",model.perf.worksets)
		peak = maxi(peak,s.plants.size())
		bank = maxi(bank,s.bank.size())
	if peak<=512 or s.cells.size()!=256:
		quit(1)
		return
	print("WIDE PASS peak ",peak," max bank ",bank)
	quit()
