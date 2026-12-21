extends SceneTree

const Stock = preload("res://scripts/research/fabric_planet/brick_stock.gd")
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const Wall = Stock.Wall
const POS := Vector2(-8.2,-1.7)
const FROM := Vector3(-1.2,1.1,3.3)
var failed := false
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		push_error(message)
		failed = true


func finish(s: Stock) -> void:
	for i in 300:
		if not s.step_wall():
			break
		check(s.audit(),"balance in flight or collapse")
		check(Index._bricks(s.packet),"invalid moving snapshot")
	check(s.wall.phase == Wall.SLEEP and s.wall.weak.is_empty() and s.wall.moving.is_empty(),"timeout")


func idle(s: Stock) -> void:
	var before := [s.wall.bakes,s.public_revision,s.publications,s.wall.age,hash(s.packet)]
	var changes := 0
	for i in 10000:
		changes += int(s.step_wall())
	check(changes==0 and before==[s.wall.bakes,s.public_revision,s.publications,s.wall.age,hash(s.packet)],
		"work while sleeping")


func damage() -> void:
	for m in 3:
		var s := Stock.new()
		check(s.setup(["P1","P2"]),"setup")
		var w := s.wall
		check(w.fire(FROM,170,m),"launch")
		finish(s)
		check(w.hp[170]<100 and w.direct==[0,1,9][m] and w.last_hit==170,"mass response")
		print("IMPACT ",Wall.MASS[m]," kg, ",w.last_energy," J, direct ",w.direct,", hp ",w.hp[170])
		if m==2:
			var c := w.centers[170]
			var v := Vector3.BACK
			check(w._sweep(c+v,c-v).x==-1,"sweep through gap")
			var rev := w.revision
			check(w.fire(Vector3(c.x,c.y,3.3),170,0),"fire into gap")
			finish(s)
			check(w.misses==1 and w.revision==rev+2 and w.direct==9,"miss through opening")


func run() -> void:
	damage()
	var s := Stock.new()
	check(s.setup(["P1","P2"]),"setup")
	var w := s.wall
	check(w.bakes==1 and w.barriers.size()==1 and w.balanced() and w.weak.is_empty(),"cold compile")
	check(Stock.Rules.blocked(w.barriers,Wall.ORIGIN),"closed wall")
	var edge := w.centers[Wall.COUNT-1]+Wall.SIZE*0.5
	var a := edge+Vector3(0.06,0.06,1)
	check(w._sweep(a,a+Vector3.FORWARD*2).x==-1,"rounded corner miss")
	a.x -= 0.03
	check(w._sweep(a,a+Vector3.FORWARD*2).x==Wall.COUNT-1,"rounded corner contact")
	idle(s)
	var spec := {"mass":2,"target":170,"revision":1}
	for field in ["mass","target","revision","force"]:
		var bad := spec.duplicate()
		bad[field] = 1000
		check(not s.construct("P1","build",field,bad,POS,false,0,[]).ok,"invalid "+field)
	check(not s.construct("P1","build","back",spec,Wall.ORIGIN+Vector2.UP*2,false,0,[]).ok,"behind")
	check(not s.construct("P1","build","far",spec,Wall.ORIGIN+Vector2.DOWN*9,false,0,[]).ok,"far")
	check(s.construct("P1","build","A",spec,POS,false,0,[]).ok,"shot")
	check(s.construct("P1","build","A",spec,POS,false,0,[]).replay,"replay")
	check(not s.construct("P1","build","B",spec,POS,false,0,[]).ok,"busy")
	finish(s)
	check(w.direct==9 and w.impacts==1 and w.bakes==2,"duplicate damage")
	check(not s.construct("P1","build","C",spec,POS,false,0,[]).ok,"stale")
	for i in [170,27]:
		check(w.fire(Vector3(1.2,1.1,3.3) if i==170 else FROM,i,2),"next shot")
		finish(s)
	check([w.direct,w.unsupported,w.overloaded,w.bakes]==[32,79,51,14],"cascade")
	check(not Stock.Rules.blocked(w.barriers,Wall.ORIGIN+Vector2(-2,0)),"opened passage")
	idle(s)
	var packet: Dictionary = s.projections(s.walls,0)[0].bricks
	check(Index._bricks(packet),"public packet")
	var invalid := packet.duplicate()
	invalid.poses = PackedByteArray()
	check(not Index._bricks(invalid),"missing poses")
	invalid = packet.duplicate()
	invalid.bag = 1
	check(not Index._bricks(invalid),"extra data")
	var shape := [w.hp.duplicate(),w.barriers.duplicate(),w.reactions.duplicate(),hash(w.rubble)]
	w.compile()
	check(shape==[w.hp,w.barriers,w.reactions,hash(w.rubble)] and w.balanced(),"idempotent compile")
	var reset := {"mass":-1,"target":-1,"revision":w.revision}
	check(not s.construct("P1","build","D",reset,POS,false,0,[Wall.ORIGIN]).ok,"occupied reset")
	check(s.construct("P1","build","E",reset,POS,false,0,[POS]).ok,"reset")
	check(s.audit() and w.hp.count(100)==320 and w.age==0 and w.barriers.size()==1,"reset state")
	if not failed:
		print("BRICK_TEST_PASS ",checks)
	quit(int(failed))
