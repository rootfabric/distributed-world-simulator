extends SceneTree
const M = preload("res://scripts/research/ecology/v2/living_patch/meristem.gd")
var failures := 0
func check(ok: bool, label: String):
	if not ok:
		failures+=1
		push_error(label)

func _init():
	var shed := 0
	for kind in [1,4]:
		var s := M.garden([kind])
		for t in 12:
			check(M.step(s),"start")
		var shade := s.duplicate(true)
		var p: Dictionary = s.plants[0]
		var removed := M.cut(s)
		check(removed>0 and M.balanced(s),"cut")
		var snap := M.Record.encode(s)
		for seg in p.wood:
			if seg.state=="gone":
				M.drop(p,seg)
		check(snap==M.Record.encode(s),"double return")
		var replay := M.restore(snap)
		if replay.is_empty():
			push_error("restore")
			quit(1)
			return
		for t in 6:
			check(M.step(s) and M.step(replay,0,true) and M.valid_body(p),"regrow")
		check(M.Record.encode(s)==M.Record.encode(replay),"restart")
		var shoots := 0
		for seg in p.wood:
			if seg.born>12 and (seg.parent==-1 if kind==4 else seg.bud==p.leader):
				shoots+=1
		check(shoots>0,"replacement")
		for t in 11:
			check(M.step(shade,-1) and M.valid_body(shade.plants[0]),"shade")
		var q: Dictionary = shade.plants[0]
		shed+=q.litter
		print(kind," removed ",removed," shoots ",shoots," pruned ",q.pruned," litter ",q.litter)
	check(shed>0,"natural shedding")
	print("AGE failures ",failures)
	quit(int(failures>0))
