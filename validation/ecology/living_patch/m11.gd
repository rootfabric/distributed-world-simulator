extends SceneTree
const W = preload("res://scripts/research/ecology/v2/living_patch/strata.gd")

func _init():
	var args := OS.get_cmdline_user_args()
	if args.size()<2 or not args[0].is_valid_int() or not args[1].is_valid_int() or int(args[0])<1:
		push_error("Expected positive ticks and integer seed")
		quit(1)
		return
	var ticks := int(args[0])
	var value := int(args[1])
	var edge := not args.has("bare")
	var model := W.new(value,edge)
	model.understory=not args.has("open")
	model.dormancy=not args.has("exposed")
	model.storms=not args.has("calm")
	var times := []
	print("understory ",model.understory," dormancy ",model.dormancy," storms ",model.storms," steps ",ticks," seed ",value," edge ",edge," initial ",model.initial)
	for t in range(ticks+1):
		if t in [0,16,40,80,120,180,240,320,450,600,800,1000,1500,2000,ticks] or t%500==0:
			var row := model.stats()
			print(t," ",row," cover ",snappedf(row[10]/655.36,0.1)," east ",snappedf(row[11]/163.84,0.1))
			if not edge and (row[1]+row[2]+row[3]+row[4])!=0:
				quit(1)
				return
			if value==20260912 and model.understory and edge and model.storms and model.dormancy:
				var file := FileAccess.open("res://artifacts/living/m11-%d.bin"%t,FileAccess.WRITE)
				if not file or not file.store_buffer(model.snapshot()):
					push_error("snapshot write failed")
					quit(1)
					return
				file.close()
		if t==ticks:
			break
		var replay := W.new() if t in [0,32,160,400,ticks-1] else null
		if replay and not replay.restore(model.snapshot()):
			push_error("restore")
			quit(1)
			return
		var start := Time.get_ticks_usec()
		model.step()
		times.append(Time.get_ticks_usec()-start)
		if replay:
			replay.step(false)
		if model.total()!=model.initial or (replay and replay.snapshot()!=model.snapshot()):
			push_error("balance or replay "+str(t)+" total "+str(model.total()))
			quit(1)
			return
	times.sort()
	print("PASS median/p99 us ",times[ticks/2]," ",times[int(ticks*0.99)]," bytes ",model.snapshot().size()," peak ",OS.get_static_memory_peak_usage())
	quit()
