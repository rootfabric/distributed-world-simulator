extends SceneTree
const Stock = preload("res://scripts/research/fabric_planet/house_stock.gd")
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const Plan = Stock.Plan
const POS := Vector2(-9.2,-1.1)
var s := Stock.new()
var h := s.home
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func verify(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)


func settle() -> void:
	var observed := false
	for k in 700:
		await physics_frame
		await physics_frame
		if not s.step_house():
			break
		verify(s.audit() and Index._house(s.packet),"balance and packet")
		if not observed and h.shots==1 and h.moving.size()>0:
			verify(h.direct==13 and h.lost==28 and h.secondary==0 and h.moving.size()==26,"initial damage")
		if h.moving.size()>0:
			observed = true
			var m := 0.0
			for g in h.moving:
				m += g.body.mass
				verify(g.body is RigidBody3D and g.body.is_inside_tree(),"dynamic body")
			for id in h.rest:
				m += h.plan.kg[id]
			verify(is_equal_approx(m,h.loose_kg),"mass accounting")
	verify(observed and h.phase==0 and h.moving.is_empty(),"sleep")
	var shapes := {}
	for id in h.rest:
		shapes[h.clusters[id].shape] = true
	verify(h.pile.get_child_count()==shapes.size() and h.rest.size()==h.hp.count(0),"compiled rubble")
	print("CYCLE ",h.shots," ticks ",h.age," direct ",h.direct," lost ",h.lost," crushed ",h.crushed,
		" decks ",h.decks," roof ",h.roofs," mass ",h.loose_kg," bodies ",h.bodies," groups ",h.groups)


func asleep() -> void:
	var before := [h.bakes,s.public_revision,s.publications,h.age,hash(s.packet),h.shell.get_child_count()]
	var changed := 0
	for i in 30000:
		changed += int(s.step_house())
	verify(changed==0 and before==[h.bakes,s.public_revision,s.publications,h.age,hash(s.packet),
		h.shell.get_child_count()],"unnecessary bake")


func run() -> void:
	root.add_child(h)
	verify(s.setup(["P1","P2"]),"setup")
	var p := h.plan
	verify(h.balanced() and h.weak.is_empty() and h.rest.is_empty(),"initial support")
	verify(p.count==560 and p.total==3804 and p.kind.count(Plan.DECK)==8 and p.kind.count(Plan.ROOF)==16,"drawing")
	verify(h.shell.get_child_count()==100,"merged solid")
	verify(not Stock.Rules.blocked(h.barriers,Plan.ORIGIN+Vector2(0,2)),"door accessible")
	verify(Stock.Rules.blocked(h.barriers,Plan.ORIGIN+Vector2(2.45,0)),"window sill")
	for y in [0.4,1.2]:
		var hit := p.intersect(Vector3(0,y,4),Vector3(0,y,-4),h.hp,0.1)
		verify((hit.x<0 if y>1 else p.facade[int(hit.x)]==1),"opening and back wall")
	var pier := Plan.ORIGIN+Vector2(-0.8,2.02)
	var key: int = p.cells[Vector3i(0,5,2)]
	var spec := {"target":key,"mass":2,"revision":h.revision}
	asleep()
	for field in ["target","mass","revision","impulse"]:
		var invalid := spec.duplicate()
		invalid[field] = 999
		verify(not s.construct("P1","build",field,invalid,POS,false,0,[]).ok,"forged "+field)
	verify(not s.construct("P1","build","far",spec,Vector2(20,20),false,0,[]).ok,"reach")
	verify(s.construct("P1","build","a",spec,POS,false,0,[POS]).ok,"shot")
	verify(s.construct("P1","build","a",spec,POS,false,0,[POS]).replay,"duplicate")
	verify(not s.construct("P2","build","b",spec,POS,false,0,[]).ok,"concurrent")
	await settle()
	verify(h.hits==1 and h.decks==3 and h.roofs==6 and h.groups==3 and h.bodies==26+h.secondary and h.rest.size()==41+h.secondary,"first hit")
	verify(not s.construct("P1","build","c",spec,POS,false,0,[]).ok,"stale")
	asleep()
	var packet := s.packet.duplicate()
	packet.poses = PackedVector3Array()
	verify(not Index._house(packet),"bad poses")
	packet = s.packet.duplicate()
	packet.inventory = []
	verify(not Index._house(packet),"leak")
	var old := h.rest.duplicate()
	var shapes := h.clusters.duplicate()
	spec = {"target":p.cells[Vector3i(0,11,2)],"mass":2,"revision":h.revision}
	verify(s.construct("P2","build","d",spec,Vector2(-6.8,-1.1),false,0,[]).ok,"second")
	await settle()
	verify(h.rest.size()==77+h.secondary and h.decks==4 and h.roofs==8 and h.compactions==2,"second hit")
	for id in old:
		verify(h.rest.has(id),"missing old rubble")
		if is_same(shapes[id],h.clusters[id]):
			verify(h.rest[id]==old[id],"undisturbed pile moved")
	asleep()
	var reset := {"mass":-1,"target":-1,"revision":h.revision}
	verify(not s.construct("P1","build","blocked",reset,POS,false,0,[pier]).ok,"occupied")
	verify(s.construct("P1","build","reset",reset,POS,false,0,[POS]).ok,"reset")
	verify(h.hp.count(100)==560 and h.shell.get_child_count()==100 and h.pile.get_child_count()==0 and s.audit(),"reset solids")
	# Weaken a loaded pier without cutting its connections. It may only
	# release after the load delay, then its lintel and deck lose support.
	var foot: int = p.cells[Vector3i(0,5,0)]
	h.hp[foot] = 1
	h._compile()
	verify(h.weak.has(foot) and h.delay>0 and h.balanced(),"weak pier")
	h.phase = h.BREAK
	for i in h.DELAY-1:
		h.tick()
		verify(h.hp[foot]==1,"delay")
	h.tick()
	verify(h.crushed>0 and h.decks>0 and h.lost>0,"overload cascade")
	await settle()
	print("HOUSE_TEST ",checks," errors ",failures)
	quit(int(failures!=0))
