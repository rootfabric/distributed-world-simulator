extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
var failed := 0

func check(ok: bool,label: String):
	if not ok:
		failed+=1
		push_error(label)

func _init():
	var sites := P.Neighborhood.new(8)
	var a := {"site":Vector2i(3500,2000),"g":P.Grove.genes(4)}
	check(sites.place(0,0,a.site),"first")
	var alone := sites.uptake(a)
	check(not sites.place(1,0,Vector2i(4250,2000)),"cross-cell exclusion")
	check(sites.place(1,0,Vector2i(4900,2000)) and sites.uptake(a)<alone,"overlap")
	check(sites.place(0,0,Vector2i(1200,1100)),"shared horizon")
	check(not sites.place(0,0,Vector2i(3200,3800)),"quota")
	check(sites.place(0,2,Vector2i(3500,2000)),"vertical separation")
	for width in [8,16]:
		var model := P.new()
		var s := model.create(20260912,"community","structural",{"grove":true,"morph":true,"spatial":true,"side":width})
		check(R.valid(s),"founders")
		var prev := R.encode(s)
		s=model.step(s)
		var old := R.decode(prev)
		check(s==model.step(old,false) and R.valid(s),"first step")
		var bad := s.duplicate(true)
		bad.plants[0].site.x+=1
		check(not R.valid(bad),"site mismatch")
		var path := "res://artifacts/living/grove7-%d-160.bin"%width
		var snapshot := R.decode(FileAccess.get_file_as_bytes(path))
		if snapshot.is_empty():
			push_error("read "+path)
			quit(1)
			return
		var next := model.step(snapshot)
		check(not next.is_empty() and model.perf.allocations==1,"one allocation")
		var clean := snapshot.duplicate()
		clean.plants=[]
		for p in snapshot.plants:
			var plant: Dictionary = p.duplicate()
			plant.erase("projection")
			clean.plants.append(plant)
		clean.bank=snapshot.bank.duplicate()
		clean.bank.reverse()
		clean.plants.reverse()
		check(next==P.new().step(clean,false),"cache and order")
		for p in snapshot.plants:
			if p.projected_stage==p.stage and not p.has("crown"):
				p.projection={-1:1}
				check(not R.valid(snapshot),"projection mismatch")
				break
		print(width," x ",width," checked")
	print("M7 failures ",failed)
	quit(int(failed>0))
