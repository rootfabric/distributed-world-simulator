extends SceneTree
const M = preload("res://scripts/research/ecology/v2/living_patch/meristem.gd")
var failures := 0
func check(ok: bool, label: String):
	if not ok:
		failures+=1
		push_error(label)

func _init():
	for kind in 6:
		var s := M.garden([kind])
		for t in 15:
			if not M.step(s):
				push_error("balance")
				quit(1)
				return
		var p: Dictionary = s.plants[0]
		check(M.valid_body(p) and p.wood.size()<M.LIMIT,"body")
		check(M.restore(M.Record.encode(s))==s,"snapshot")
		print(kind," ",p.wood.size()," buds ",p.buds.size()," order ",p.wood.map(func(a):return a.order).max()," mass ",p.mass," height ",p.wood.map(func(a):return a.end.y).max())
	var dry := M.garden([1],19,0)
	check(M.step(dry) and dry.plants[0].wood.is_empty(),"unfunded growth")
	var a := M.garden([1,4],19,50000000,1.25)
	var b := a.duplicate(true)
	for t in 18:
		if t==11:
			b = M.restore(M.Record.encode(b))
		check(M.step(a) and M.step(b,0,true) and a==b,"order and restart")
		for p in a.plants:
			check(M.valid_body(p),"paid thickness")
	var broken := a.duplicate(true)
	broken.plants[0].wood[0].load+=1
	check(M.restore(M.Record.encode(broken)).is_empty(),"wrong thickness")
	for kind in [1,4]:
		for screen in [-1,0,1]:
			var s := M.garden([kind])
			for t in 15:
				check(M.step(s,screen),"exposure")
			var x := 0.0
			for seg in s.plants[0].wood:
				x+=seg.end.x
			x/=s.plants[0].wood.size()
			print("kind ",kind," screen ",screen," mean x ",x)
			check(not screen or screen*x>0.1,"growth follows light")
			var old: Array = s.plants[0].wood.duplicate(true)
			check(M.step(s,-screen),"light change")
			for i in old.size():
				check(old[i].end==s.plants[0].wood[i].end and old[i].load<=s.plants[0].wood[i].load,"history")
	print("MORPH failures ",failures)
	quit(int(failures>0))
