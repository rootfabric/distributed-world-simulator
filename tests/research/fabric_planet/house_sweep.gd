extends SceneTree
const House = preload("res://scripts/research/fabric_planet/house.gd")


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var plan := House.Plan.new()
	var h := House.new()
	root.add_child(h)
	h.setup(plan)
	var longest := 0
	var n := 0
	for y in [0,3,7,11]:
		for x in [0,2,4,5,10,11,13,15]:
			h.reset()
			if not h.fire(Vector3(-1.2,1.18,4.9),plan.cells[Vector3i(0,x,y)],2):
				quit(1)
				return
			for k in 600:
				await physics_frame
				await physics_frame
				if not h.tick():
					break
			if h.phase!=0 or not h.balanced() or h.hits!=1 or h.rest.size()!=h.hp.count(0):
				print("FAILED ",x," ",y," ",h.age)
				quit(1)
				return
			n += 1
			longest = maxi(h.age,longest)
	print("STRESS ",n," longest ",longest)
	quit()
