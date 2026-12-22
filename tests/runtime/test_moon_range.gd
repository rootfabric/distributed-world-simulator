extends SceneTree

const Site = preload("res://scripts/world/moon_range/site.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Session = preload("res://scripts/world/earth/hill/hill_session.gd")
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const M = Session.M
var failed := false


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		printerr("FAILED ",label)


func _initialize() -> void:
	var soil := Soil.new()
	var session := Session.new()
	check(Site.configure(session,soil),"setup")
	var h := session.h
	check(h.gravity == Site.G and h.lunar,"lunar physics")
	for i in 6:
		var x: float = h.CENTERS[i]
		var feet := Vector3(x,.04,-13.5)
		var k := Vector3i(int(x*4),39,-54)
		check(soil.distance(feet+Vector3.UP) > .3 and soil.distance(feet) >= -.001,"entrance %d" % i)
		check(h.material_at(k) == M.LOOSE and h.material_at(k+Vector3i.DOWN) == M.HARD,"regolith")
		check(h.material_at(k+Vector3i.DOWN*8) == M.BRECCIA,"fractured rock")
	check(h.material_at(Vector3i(-64,20,-54)) == M.ROCK,"bedrock")
	check(h.profiles[M.LOOSE].hardness_pa < h.profiles[M.HARD].hardness_pa,"mechanics")
	var p := Vector3(-16,.04,-13.5)
	Movement.moon_floor = soil
	var mover := Movement.new()
	mover._floor_override = soil
	check(mover._body_fits(p,Vector3.UP),"tp clearance")
	mover._floor_override = null
	var prev := {"position":{"x":Site.X-16,"y":1.5,"z":-6.},"velocity":{"x":0.,"y":0.,"z":0.}}
	var next := prev.duplicate(true)
	mover.project_excavation(prev,next,{},.1)
	check(is_equal_approx(next.velocity.y,-.162),"free fall")
	var row := {"position":{"x":Site.X-16,"y":0.,"z":-13.5},"orientation_yaw":0.,"transport_session_id":"test"}
	var result := session.act(soil,"a",row,-1.32,1,"shovel",[])
	print("cut ",result," ",h.accounts)
	check(result.has("notice") and h.accounts.has("a/0"),"mine")
	var replica := Session.new()
	replica.h.lunar = true
	check(replica._decode(session._encode()) and replica.h.accounts == h.accounts,"reload")
	check(not session.reset(soil,"hill earth"),"gravity locked")
	check(session.reset(soil,"hill 1") and h.gravity == Site.G,"reset")
	var compact := h.Ram.apply(h,Vector3(-40,.85,-16.5),Vector3(-40,0,-14.5))
	check(compact.has("compaction"),"regolith compaction")
	print("MOON RANGE ", "FAIL" if failed else "PASS")
	Movement.moon_floor = null
	quit(1 if failed else 0)
