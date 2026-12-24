extends SceneTree

const View = preload("res://scripts/construction/workshop/client.gd")
const Model = View.Model
const SPAWN := Vector3(12,0,3)
var checks := 0
var failures := 0


class Net:
	signal workshop_changed
	var workshop_frame := {"book":[],"held":[],"note":""}

	func get_local_player_record() -> Dictionary:
		return {"position":{"x":12.,"y":0.,"z":3.}}


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ",what)


func run() -> void:
	var view := View.new()
	view.net = Net.new()
	root.add_child(view)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	camera.position = SPAWN+Vector3.UP*1.65
	camera.look_at(Vector3(14,.75,-1))
	camera.force_update_transform()
	var world := view.model
	world.seed_room()
	view.aim(camera,SPAWN)
	var front := view.target
	var initial := world.snapshot()
	check(front>0 and world.get_part(front).k=="half","front partition")
	var ids := world.connected_ids(front)
	check(ids.size()==28,"all workshop rows")
	var tokens := ids.map(func(id):return str(id))
	check(world.capture(tokens,SPAWN).is_empty(),"remote manual group remains forbidden")
	check(not world.execute("a",world.revision,["group","remote"]+tokens,SPAWN,[SPAWN]).is_empty(),"server still checks range")
	var event := InputEventKey.new()
	event.physical_keycode = KEY_C
	event.pressed = true
	event.ctrl_pressed = true
	check(view.input(event),"Ctrl+C handled")
	print("SPAWN target=",front," editor=",view.board.visible," parts=",view.board.pieces.size()," hint=",view.note)
	check(view.board.visible and view.board.pieces.size()==104,"copy complete at spawn")
	check(world.snapshot()==initial,"read only")
	view.board.click("close")
	view.last_feet = Vector3(12,0,20)
	check(not view.command(["editor","capture",str(front)]).success,"reject far target")
	view.last_feet = SPAWN
	check(view.command(["editor","capture",str(front)]).success,"agent capture near target")
	check(view.board.visible and view.board.pieces.size()==104,"agent sees same grid")
	view.board.click("close")
	check(not view.command(["editor","capture","-2"]).success,"unregistered site")
	view.active = false
	view.overlay.visible = false
	check(view.input(event) and view.board.visible and view.active,"Ctrl+C from walk")
	view.board.click("close")
	# A previously saved section can itself span the reach boundary.
	var clone := View.Blueprint.prototype("Room",view.board.pieces)
	clone.merge({"x":1200,"z":-300},true)
	world.rows = [clone]
	world.rebuild()
	check(not world.capture(["1"],SPAWN).size(),"large manual selection still outside reach")
	check(world.grid_draft(1,SPAWN).get("pieces",[]).size()==104,"copy previously placed section")
	check(not world.execute("a",world.revision,["take","1"],SPAWN+Vector3.RIGHT*40,[SPAWN]).is_empty(),"no remote take")
	check(world.grid_draft(0,SPAWN).has("error"),"floor miss")
	check(world.grid_draft(999,SPAWN).has("error"),"unknown target")
	var extra := clone.duplicate(true)
	extra.id = 2
	extra.z -= 413
	extra.parent = 1
	world.rows.append(extra)
	world.rebuild()
	check(world.grid_draft(1,SPAWN).get("pieces",[]).size()==208,"connected copy exceeds former 128")
	camera.free()
	view.free()
	print("GRID7 ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
