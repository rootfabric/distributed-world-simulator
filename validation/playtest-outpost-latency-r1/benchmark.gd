extends SceneTree

const Checkpoint = preload("res://scripts/persistence/authoritative_checkpoint.gd")
const Repo = preload("res://scripts/persistence/authoritative_recovery_repository.gd")
const Utils = preload("res://scripts/network/contracts/network_contract_utils.gd")
const Outpost = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_outpost.gd")

var phases := {}
var start := 0
func mark(phase: String):
	var next := Time.get_ticks_usec()
	if not phase.is_empty():
		phases[phase] = (next - start) / 1000.0
	start = next

func _initialize():
	var path := OS.get_environment("DWS_BENCH_PATH")
	var folder := "res://artifacts/bench-%d" % OS.get_process_id()
	var repo := Repo.new()
	assert(repo.configure(folder).success)
	var raw := FileAccess.get_file_as_string(path.path_join("world/authoritative-checkpoint.json"))
	var blob := FileAccess.get_file_as_string("res://artifacts/cut.txt")
	mark("")
	var state := Outpost.run(blob)
	mark("shadow")
	assert(not state.has("error"))
	var current: Dictionary = JSON.parse_string(raw)
	mark("parse")
	var data := Utils.canonicalize(current)
	mark("normalize")
	assert(data.success)
	assert(Checkpoint.validate(current).success)
	mark("validate")
	var chk := Checkpoint.create(current.checkpoint_id, int(current.generation)+1, int(current.generation),
		current.authority_state, current.replay_state, "", current.committed_at_tick)
	mark("construct")
	assert(Checkpoint.validate_progression(chk,current).success)
	mark("progress")
	assert(repo.save_atomic(current).success)
	mark("seed")
	assert(repo.save_atomic(chk).success)
	mark("save")
	assert(repo.load_committed().details.checkpoint.checksum == chk.checksum)
	mark("load")
	print("PROFILE ",JSON.stringify(phases)," ",chk.checksum)
	quit()
