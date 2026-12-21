extends SceneTree
const M = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
func _init():
	var m := M.new()
	var s := m.create(20260912,"community","off",{"grove":true})
	var alt := M.new()
	var start := Time.get_ticks_msec()
	var late := [0,0,0,0,0,0,0,0]
	for t in range(1,10001):
		var action := "clear" if t==150 else ""
		if t<=50:
			var copy := s.duplicate(true)
			copy.bank.reverse()
			var b := alt.step(copy,true,action)
			if b!=m.step(s,false,action):
				push_error("order")
				quit(1)
				return
		s = m.step(s,false,action)
		if s.is_empty():
			push_error(m.error)
			quit(1)
			return
		if t>9500:
			for event in s.events:
				if event[0]=="birth":
					late[s.history[event[1]].g.habit]+=1
		if t in [10,40,100,151,200,500] or t%1000==0:
			var n := [0,0,0,0,0,0,0,0]
			for p in s.plants:
				n[p.g.habit]+=1
			print(t," ",n," bank ",s.bank.size()," born ",s.history.size()," elapsed ",Time.get_ticks_msec()-start)
	print("GROVE COMPLETE late recruitment ",late)
	quit()
