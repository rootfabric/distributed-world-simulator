extends SceneTree
const Demo = preload("res://scripts/research/fabric_planet/building_range.tscn")
var s
func _initialize():
	call_deferred("run")

func settle():
	for i in 5500:
		if not s._busy() and not s.auto:
			return
		await physics_frame
	print("TIMEOUT")
	quit(1)

func visible(b):
	var best = {}
	var kg = 0
	for i in b.debris.parked.size():
		var g = b.debris.parked[i]
		if g.kg <= kg or absf(b.Cut.bounds(g.parts).size.y-0.24)>0.0001:
			continue
		for part in g.parts:
			var p = s.camera.unproject_position(g.body.to_global(part.get_center()))
			var hit = s._target_at(p)
			if hit.get("kind")=="parked" and hit.tower==b and hit.key==i:
				best = {"pixel":p,"mat":g.material_id,"kg":g.kg,"form":g.form!=null,"size":b.Cut.bounds(g.parts).size}
				kg=g.kg
				break
	return best

func run():
	s=Demo.instantiate()
	root.add_child(s)
	await physics_frame
	print(s.scene_file_path," script=",s.get_script().resource_path)
	for mode in [1,0]:
		s.floors=5
		s.power=1
		s.top=false
		s.reset(true)
		await settle()
		print("auto end power=",s.ENERGIES[s.power]," shots=",s.shots," lost=",s.models[2].deck_losses)
		if mode==0:
			s.power=0
		for b in s.models:
			var info=visible(b)
			if info.is_empty():
				print("NO TARGET")
				quit(1)
				return
			var n=b.debris.splits
			var prior=s.local_hits
			s._manual(info.pixel)
			await settle()
			if s.local_hits!=prior+1 or absf(b.balance())>=0.001:
				print("FAIL")
				quit(1)
				return
			print("REHIT ",s.ENERGIES[s.power]," ",info," -> ",s.message," splits+ ",b.debris.splits-n," mass=",b.balance())
	print("DEMO shots=6 failures=0")
	s.free()
	quit()
