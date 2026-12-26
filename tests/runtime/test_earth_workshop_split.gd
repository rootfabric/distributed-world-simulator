extends "res://tests/runtime/test_earth_workshop_identity.gd"


var workshop_frame := {}


func workshop_edit(args: Array,revision: int) -> bool:
	check(revision==server.model.revision,"client passes current revision")
	edit("p"," ".join(args))
	return true


func cut_from_keyboard(id: int) -> void:
	var client := preload("res://scripts/construction/workshop/client.gd").new()
	root.add_child(client)
	workshop_frame = host.frames.p
	client.net = self
	client.model.load_frame(workshop_frame)
	client.target = id
	var event := InputEventKey.new()
	event.pressed = true
	event.physical_keycode = KEY_X
	event.shift_pressed = true
	check(client.input(event) and client.pending=="cut","Shift+X sends cut")
	client.free()


func run() -> void:
	check(boot(),"first boot")
	edit("p","put cube 1200 0 0 0 0")
	var id: int = server.model.serial
	var key: String = server.model.grid_info(id).id
	edit("p","put cube 1200 50 0 0 %d"%id)
	edit("p","put cube 1200 100 0 0 %d"%(id+1))
	edit("p","put cube 1200 150 0 0 %d"%(id+2))
	edit("q","put cube 1250 0 0 0 0")
	var neighbor := server.model.grid_info(id+4)
	edit("q","cut %d"%(id+1),false)
	cut_from_keyboard(id+1)
	check_split(id,key,neighbor)
	edit("p","undo")
	check(server.model.grid_info(id).members.size()==4 and server.model.get_part(id+2).y==100,"undo restores mount and height")
	var hit := server._pick(Vector3(12,.75,3),Vector3.FORWARD,4.)
	check(hit.id==id+1,"pick structural mount")
	var rev: int = server.model.revision
	check(server._strike(hit,1000000.).stage=="broken","server strike destroys mount")
	check(server.model.revision==rev+1,"single atomic revision")
	check_split(id,key,neighbor)
	var state := server.model.snapshot()
	check(boot() and state==server.model.snapshot(),"split survives restart")
	edit("q","remove %d"%id,false)
	edit("p","put cube 1100 0 0 0 0")
	var root_id: int = server.model.serial
	var original := server.model.grid_info(root_id)
	edit("p","put cube 1100 50 0 0 %d"%root_id)
	edit("p","put cube 1100 100 0 0 %d"%(root_id+1))
	edit("p","cut %d"%(root_id+1))
	check(server.model.grid_info(root_id).id==original.id,"equal mass and size choose lowest id")
	check(server.model.grid_info(root_id+2).id!=original.id,"contact does not merge components")
	# A heavier single block wins against two separate lighter branches.
	edit("p","put cube 950 0 0 0 0")
	root_id = server.model.serial
	original = server.model.grid_info(root_id)
	edit("p","put cube 950 50 0 0 %d"%root_id)
	edit("p","put block 950 100 0 0 %d"%(root_id+1))
	edit("p","put cube 900 50 0 0 %d"%(root_id+1))
	edit("p","cut %d"%(root_id+1))
	check(server.model.grid_info(root_id+2).id==original.id,"mass breaks tie before row id")
	var left := server.model.grid_info(root_id+3)
	var base := server.model.grid_info(root_id)
	check(base.id!=original.id and left.id!=original.id and base.id!=left.id,"each smaller component gets a unique id")
	check(left.owner=="a" and base.owner=="a","all branches inherit ownership")
	check(boot() and server.model.grid_info(root_id+3)==left,"multiple branches survive restart")
	finish("GRID4_WORKSHOP")


func check_split(id: int,key: String,neighbor: Dictionary) -> void:
	var replica := Model.new()
	replica.load_frame(host.frames.q)
	check(host.frames.p.rows==host.frames.q.rows and host.frames.q.rev==server.model.revision,"both clients receive split")
	check(replica.get_part(id+1).is_empty(),"only mount destroyed")
	check(replica.grid_info(id+2).id==key and replica.grid_info(id+3).id==key,"larger branch keeps identity")
	check(replica.get_part(id+2).parent==0 and replica.get_part(id+2).y==50 and replica.get_part(id+3).y==100,"rigid landing")
	check(replica.grid_info(id).id!=key and replica.grid_info(id).owner=="a" and replica.grid_info(id+2).owner=="a","new id inherits owner")
	check(replica.grid_info(id+4).id==neighbor.id and replica.grid_info(id+4).owner=="b","neighbor untouched")
