extends SceneTree

const Target = preload("res://scripts/runtime/networked_gameplay/i2s/canonical_world_item_target.gd")
const Graph = preload("res://scripts/runtime/networked_gameplay/m4/canonical_multiplayer_item_graph_service.gd")
const LAMP := "item/grip/lamp/1"
const CRATE := "item/grip/crate/1"
const GIVE := {"item_id": LAMP, "recipient": "b"}
const CONTEXT := {
	"player_position": {"x": -5, "y": 0, "z": 0},
	"interaction_origin": {"x": -5, "y": 0.9, "z": 0},
	"view_direction": {"x": 0, "y": 0, "z": -1},
	"orientation_yaw": 0,
	"recipient": "b", "recipient_position": {"x": -5, "y": 0, "z": -2},
}
var graph := Graph.new()
var failures := 0
var sequence := 0

func _check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error(label)

func _act(player: String, kind: String, payload: Dictionary, expected := "", context := CONTEXT) -> Dictionary:
	var before := graph.create_snapshot()
	sequence += 1
	var result := graph.execute(player, 1, "op/%d" % sequence, kind, payload, context)
	_check(result.error_code == expected and result.success == expected.is_empty(), kind + " " + str(result.error_code))
	var after := graph.create_snapshot()
	if not expected.is_empty():
		_check(before == after, "no mutation on rejection " + kind)
	else:
		_check(after.revision == before.revision + 1, "single revision")
		_check(graph.validate_durable_state(graph.export_durable_state()).success, "valid graph")
	return result

func interact_world_item(_id: String) -> void:
	pass

func was_carried(id: String) -> bool:
	return id == LAMP

func _check_slow_render(snapshot: Dictionary) -> void:
	var target := Target.new()
	for item in snapshot.items:
		if item.item_id == LAMP:
			_check(target.setup(self, item).success, "new world visual")
			target._process(1.2)
			_check(target.flight_frames == 1 and target.flight_fraction() < 1, "late frame still in flight")
			var progress := target.flight_fraction()
			target.apply_canonical_record(item)
			_check(target.flight_fraction() == progress and target.flight_frames == 1, "snapshot preserves arc")
			for frame in 12:
				target._process(0.1)
			_check(target.flight_fraction() == 1.0 and target._carry_visual.position == Vector3.ZERO, "landed")
	target.free()

func _initialize() -> void:
	_check(graph.setup("authority/test", 1, {"playable_sandbox": true, "grip_fixtures": true}).success, "setup")
	for player in ["a", "b"]:
		graph.ensure_player(player)
	var lamp := {"item_id": LAMP}
	_act("a", "item.pickup", lamp)
	_act("a", "grip.toggle", lamp)
	_act("a", "item.pickup", {"item_id": CRATE}, "GRIP_HANDS_BUSY")
	_act("b", "grip.throw", lamp, "PLAYER_PERMISSION_DENIED")
	_act("b", "item.pickup", lamp, "ITEM_ALREADY_CLAIMED")
	_act("b", "item.transfer", {"item_id": CRATE, "target_container_id": "inventory/b"}, "PLAYER_PERMISSION_DENIED")
	_act("a", "grip.give", {"item_id": LAMP, "recipient": "a"}, "GRIP_RECIPIENT_UNAVAILABLE")
	var offline := CONTEXT.duplicate(true)
	offline.erase("recipient")
	_act("a", "grip.give", GIVE, "GRIP_RECIPIENT_UNAVAILABLE", offline)
	var far := CONTEXT.duplicate(true)
	far.recipient_position.z = -10
	_act("a", "grip.give", GIVE, "GRIP_RECIPIENT_TOO_FAR", far)
	_act("b", "item.pickup", {"item_id": CRATE})
	_act("a", "grip.give", GIVE, "GRIP_HANDS_BUSY")
	_act("b", "item.drop", {"item_id": CRATE})
	var sent := _act("a", "grip.give", GIVE)
	var replay := graph.execute("a", 1, "op/%d" % sequence, "grip.give", GIVE, CONTEXT)
	_check(replay.get("replay", false) and sent.snapshot == graph.create_snapshot(), "exact replay")
	var restored := Graph.new()
	restored.setup("authority/test", 1)
	_check(restored.restore_durable_state(graph.export_durable_state()).success, "restore")
	_check(restored.create_snapshot().checksum == graph.create_snapshot().checksum, "restored ownership and light")
	graph = restored
	_act("a", "grip.throw", lamp, "PLAYER_PERMISSION_DENIED")
	_act("b", "grip.throw", lamp)
	_act("b", "item.pickup", lamp, "GRIP_IN_FLIGHT")
	_check_slow_render(graph.create_snapshot())
	print("GRIP_GRAPH actions=", sequence, " failures=", failures)
	quit(int(failures > 0))
