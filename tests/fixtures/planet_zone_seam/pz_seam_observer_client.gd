extends SceneTree

const Support = preload("res://scripts/runtime/networked_gameplay/sm1/sm1_6_process_support.gd")

# Planet-zone seam observer/driver client (r1).
#
# Drives one player across a bounded surface patch on Earth (Authority B,
# "SURFACE PATCH near spawn") into universe-owned space (Authority A,
# "UNIVERSE") and back, four handoffs total. Renders the transect with a
# clearly visible zone boundary, the items of the currently owning authority,
# the moving player, and a HUD showing the current owning server. Measures
# command latency, pivot pause and per-authority item visibility.

const OPTION_SPEC := {
	"console-clients": {"kind": "bool", "default": false},
	"client-id": {"kind": "string", "default": "", "required": true},
	"host": {"kind": "string", "default": "127.0.0.1"},
	"port": {"kind": "int", "default": 0, "required": true},
	"result-file": {"kind": "string", "default": "", "required": true},
	"timeout-ms": {"kind": "int", "default": 180000},
}

const PATCH_MIN_X := 0.0
const PATCH_MAX_X := 100.0
const WORLD_MIN_X := -80.0
const WORLD_MAX_X := 180.0

# Spawn at x=50 inside the surface patch (Authority B is the bootstrap owner).
const COMMANDS := [
	{"operation_id": "operation/pz/seam/1", "input_sequence": 1, "command_kind": "ACTION", "delta_x": 0.0},
	{"operation_id": "operation/pz/seam/2", "input_sequence": 2, "command_kind": "MOVE", "delta_x": -60.0},
	{"operation_id": "operation/pz/seam/3", "input_sequence": 3, "command_kind": "ACTION", "delta_x": 0.0},
	{"operation_id": "operation/pz/seam/4", "input_sequence": 4, "command_kind": "MOVE", "delta_x": 65.0},
	{"operation_id": "operation/pz/seam/5", "input_sequence": 5, "command_kind": "ACTION", "delta_x": 0.0},
	{"operation_id": "operation/pz/seam/6", "input_sequence": 6, "command_kind": "MOVE", "delta_x": 60.0},
	{"operation_id": "operation/pz/seam/7", "input_sequence": 7, "command_kind": "ACTION", "delta_x": 0.0},
	{"operation_id": "operation/pz/seam/8", "input_sequence": 8, "command_kind": "MOVE", "delta_x": -65.0},
	{"operation_id": "operation/pz/seam/9", "input_sequence": 9, "command_kind": "ACTION", "delta_x": 0.0},
]

const ZONE_UNIVERSE_LABEL := "SERVER A — UNIVERSE (whole system + Earth surface)"
const ZONE_PATCH_LABEL := "SERVER B — SURFACE PATCH (Earth, near spawn)"

var _options: Dictionary = {}
var _boundary = null
var _peer_id := "peer/enet/sm1/gateway"
var _client_id := ""
var _started_ms := 0
var _started_usec := 0
var _hello_sent := false
var _start_received := false
var _finished := false
var _command_index := 0
var _command_results := 0
var _command_send_usec: Dictionary = {}
var _connect_count := 0
var _reconnect_count := 0
var _respawn_count := 0
var _gateway_endpoint_id := ""
var _epochs: Array = []
var _revisions: Array = []
var _route_history: Array = []
var _last_authority := ""
var _last_state: Dictionary = {}
var _last_zone_view: Dictionary = {}
var _latency_us: Array = []
var _pivot_pause_us: Array = []
var _last_state_epoch := 0
var _last_state_usec := 0
var _item_visibility: Array = []
var _step_ms := 0
var _step_pending := false

var _root: Window = null
var _draw: Control = null
var _hud_zone: Label = null
var _hud_detail: Label = null
var _hud_route: Label = null


func _initialize() -> void:
	var parsed: Dictionary = Support.parse_options(OS.get_cmdline_user_args(), OPTION_SPEC)
	if not bool(parsed.get("success", false)):
		_finish_failure("INVALID_OPTIONS", {"errors": parsed.get("errors", [])})
		return
	_options = parsed["options"]
	_client_id = String(_options["client-id"])
	if _client_id not in ["a", "b"]:
		_finish_failure("CLIENT_ID_INVALID", {})
		return
	_step_ms = maxi(0, int(OS.get_environment("DWS_PZ_STEP_MS")))
	if not Support.matches_display(DisplayServer.get_name()):
		_finish_failure("HEADLESS_DISPLAY_REQUIRED" if Support.console_clients() else "GRAPHICAL_DISPLAY_REQUIRED", {"display_server": DisplayServer.get_name()})
		return
	_boundary = Support.make_boundary()
	if _boundary == null:
		_finish_failure("BOUNDARY_CONFIGURE_FAILED", {})
		return
	var connected: Dictionary = _boundary.connect_client(
		Support.endpoint(String(_options["host"]), int(_options["port"])),
		_peer_id,
		"transport-session/pz/seam-client-%s" % _client_id,
		"route/pz/seam-client-%s" % _client_id,
		1)
	if not bool(connected.get("success", false)):
		_finish_failure(String(connected.get("error_code", "CONNECT_FAILED")), {})
		return
	_connect_count = 1
	_started_ms = Time.get_ticks_msec()
	_started_usec = Time.get_ticks_usec()
	if not Support.console_clients():
		_build_ui()
	Support.write_state(String(_options["result-file"]), "CONNECTING", {
		"client_id": _client_id,
		"display_server": DisplayServer.get_name(),
		"rendering_method": RenderingServer.get_current_rendering_method(),
	})


func _process(_delta: float) -> bool:
	if _finished or _boundary == null:
		return false
	var polled: Dictionary = _boundary.poll_events(128)
	if not bool(polled.get("success", false)):
		_finish_failure(String(polled.get("error_code", "CLIENT_POLL_FAILED")), {})
		return false
	for raw in polled.get("details", {}).get("events", []):
		var event: Dictionary = Dictionary(raw)
		var event_type := String(event.get("event_type", ""))
		if event_type == "PEER_CONNECTED":
			if not Support.mark_ready(_boundary, _peer_id):
				_finish_failure("GATEWAY_PEER_NOT_READY", {})
				return false
		elif event_type == "PEER_DISCONNECTED" and not _finished:
			_finish_failure("GATEWAY_DISCONNECTED_BEFORE_COMPLETE", {})
			return false
		elif event_type == "MESSAGE_RECEIVED":
			var payload := Support.payload_from_event(event)
			if not payload.is_empty():
				_handle(payload)
	if not _hello_sent and String(_boundary.get_peer_snapshot(_peer_id).get("state", "")) == "READY":
		_send_hello()
	_boundary.flush_outbound(128)
	_refresh_ui()
	if Time.get_ticks_msec() - _started_ms > int(_options.get("timeout-ms", 180000)):
		_finish_failure("CLIENT_TIMEOUT", {})
	return false


func _handle(payload: Dictionary) -> void:
	var type := String(payload.get("type", ""))
	match type:
		"START":
			_handle_start(payload)
		"STATE":
			_handle_state(payload)
		"COMMAND_RESULT":
			_handle_command_result(payload)
		"COMPLETE":
			_finish_success(payload)
		"ERROR":
			_finish_failure(String(payload.get("error_code", "GATEWAY_ERROR")), {"payload": payload})


func _handle_start(payload: Dictionary) -> void:
	if _start_received:
		_finish_failure("DUPLICATE_START", {})
		return
	_start_received = true
	_gateway_endpoint_id = String(payload.get("gateway_endpoint_id", ""))
	if _gateway_endpoint_id != Support.GATEWAY_ENDPOINT_ID:
		_finish_failure("GATEWAY_ENDPOINT_CHANGED", {"gateway_endpoint_id": _gateway_endpoint_id})
		return
	if _client_id == "a":
		_maybe_send_next_command()


func _handle_state(payload: Dictionary) -> void:
	var now := Time.get_ticks_usec()
	var epoch := int(payload.get("authority_epoch", 0))
	if _last_state_epoch != 0 and epoch != _last_state_epoch:
		_pivot_pause_us.append(int(now - _last_state_usec))
	_last_state_epoch = epoch
	_last_state_usec = now
	var state_value = payload.get("shared_state", {})
	if not state_value is Dictionary:
		return
	_last_state = Dictionary(state_value).duplicate(true)
	var zone_view_value = payload.get("zone_view", {})
	if zone_view_value is Dictionary and not zone_view_value.is_empty():
		_record_zone_view(Dictionary(zone_view_value))
	var revision := int(_last_state.get("world_revision", 0))
	if not _epochs.has(epoch):
		_epochs.append(epoch)
	if not _revisions.has(revision):
		_revisions.append(revision)
	var authority_id := String(payload.get("active_authority_id", ""))
	if authority_id != _last_authority:
		_last_authority = authority_id
		_route_history.append(authority_id)


func _record_zone_view(zone_view: Dictionary) -> void:
	if zone_view.hash() == _last_zone_view.hash():
		return
	_last_zone_view = zone_view
	var visible_ids: Array = []
	for raw in zone_view.get("home_items", []):
		visible_ids.append(String(Dictionary(raw).get("id", "")))
	_item_visibility.append({
		"authority_id": String(zone_view.get("authority_id", "")),
		"zone_label": String(zone_view.get("zone_label", "")),
		"player_position_x": float(_last_state.get("position_x", 0.0)),
		"visible_item_ids": visible_ids,
	})


func _handle_command_result(payload: Dictionary) -> void:
	if _client_id != "a":
		_finish_failure("OBSERVER_RECEIVED_COMMAND_RESULT", {})
		return
	if not bool(payload.get("success", false)):
		_finish_failure(String(payload.get("error_code", "COMMAND_REJECTED")), {"payload": payload})
		return
	var request_id := String(payload.get("request_id", ""))
	if _command_send_usec.has(request_id):
		_latency_us.append(int(Time.get_ticks_usec() - int(_command_send_usec[request_id])))
		_command_send_usec.erase(request_id)
	_command_results += 1
	_command_index += 1
	_step_pending = false
	_maybe_send_next_command()


func _send_hello() -> void:
	var sent: Dictionary = Support.send(_boundary, _peer_id, {"type": "HELLO", "client_id": _client_id})
	if not bool(sent.get("success", false)):
		_finish_failure(String(sent.get("error_code", "HELLO_SEND_FAILED")), {})
		return
	_hello_sent = true


func _maybe_send_next_command() -> void:
	if _client_id != "a" or _finished or _step_pending or _command_index >= COMMANDS.size():
		return
	if _step_ms > 0:
		_step_pending = true
		var timer := create_timer(maxf(0.05, float(_step_ms) / 1000.0))
		timer.timeout.connect(_dispatch_delayed_command)
	else:
		_dispatch_delayed_command()


func _dispatch_delayed_command() -> void:
	_step_pending = false
	if _finished or _client_id != "a" or _command_index >= COMMANDS.size():
		return
	var command: Dictionary = Dictionary(COMMANDS[_command_index])
	var request_id := "client-a/request/%d" % (_command_index + 1)
	_command_send_usec[request_id] = Time.get_ticks_usec()
	var sent: Dictionary = Support.send(_boundary, _peer_id, {
		"type": "EXECUTE",
		"request_id": request_id,
		"operation_id": String(command["operation_id"]),
		"input_sequence": int(command["input_sequence"]),
		"command_kind": String(command["command_kind"]),
		"delta_x": float(command["delta_x"]),
	})
	if not bool(sent.get("success", false)):
		_finish_failure(String(sent.get("error_code", "COMMAND_SEND_FAILED")), {"command_index": _command_index})


func _finish_success(payload: Dictionary) -> void:
	if _finished:
		return
	var expected_epochs := [1, 2, 3, 4, 5]
	var expected_revisions := [1, 2, 3, 4, 5, 6, 7, 8, 9]
	var expected_routes := [Support.AUTHORITY_B, Support.AUTHORITY_A, Support.AUTHORITY_B, Support.AUTHORITY_A, Support.AUTHORITY_B]
	var passed := _connect_count == 1 \
		and _reconnect_count == 0 \
		and _respawn_count == 0 \
		and _gateway_endpoint_id == Support.GATEWAY_ENDPOINT_ID \
		and _epochs == expected_epochs \
		and _revisions == expected_revisions \
		and _route_history == expected_routes \
		and _pivot_pause_us.size() == 4 \
		and String(payload.get("active_authority_id", "")) == Support.AUTHORITY_B \
		and int(payload.get("authority_epoch", 0)) == 5 \
		and int(payload.get("world_revision", 0)) == 9
	if _client_id == "a":
		passed = passed and _command_index == COMMANDS.size() and _command_results == COMMANDS.size() and _latency_us.size() == COMMANDS.size()
	else:
		passed = passed and _command_index == 0 and _command_results == 0
	var report := {
		"schema": "planet_simulator.planet_zone_seam_client_report.v1",
		"state": "COMPLETE" if passed else "FAILED",
		"passed": passed,
		"process_id": OS.get_process_id(),
		"client_id": _client_id,
		"display_server": DisplayServer.get_name(),
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"gateway_endpoint_id": _gateway_endpoint_id,
		"connect_count": _connect_count,
		"reconnect_count": _reconnect_count,
		"respawn_count": _respawn_count,
		"epochs": _epochs.duplicate(),
		"revisions": _revisions.duplicate(),
		"route_history": _route_history.duplicate(),
		"commands_sent": _command_index,
		"command_results": _command_results,
		"final_position_x": float(_last_state.get("position_x", 0.0)),
		"metrics": {
			"duration_us": int(Time.get_ticks_usec() - _started_usec),
			"command_latency": _stats(_latency_us),
			"pivot_pause": _stats(_pivot_pause_us),
			"handoff_pivots": _pivot_pause_us.size(),
		},
		"command_latency_us": _latency_us.duplicate(),
		"pivot_pause_us": _pivot_pause_us.duplicate(),
		"item_visibility": _item_visibility.duplicate(),
		"final_zone_view": _last_zone_view.duplicate(),
	}
	Support.write_json(String(_options["result-file"]), report)
	_finished = true
	_boundary.stop()
	print("PZ_SEAM_CLIENT_COMPLETE id=%s passed=%s" % [_client_id, str(passed)])
	quit(0 if passed else 1)


func _finish_failure(error_code: String, details: Dictionary) -> void:
	if _finished:
		return
	_finished = true
	Support.write_json(String(_options.get("result-file", "")), {
		"schema": "planet_simulator.planet_zone_seam_client_report.v1",
		"state": "FAILED", "passed": false, "process_id": OS.get_process_id(),
		"client_id": _client_id, "failure_code": error_code, "details": details,
		"display_server": DisplayServer.get_name(),
		"connect_count": _connect_count, "reconnect_count": _reconnect_count, "respawn_count": _respawn_count,
		"route_history": _route_history.duplicate(),
		"item_visibility": _item_visibility.duplicate(),
	})
	if _boundary != null:
		_boundary.stop()
	push_error("PZ seam client failed: %s" % error_code)
	quit(1)


func _stats(values: Array) -> Dictionary:
	if values.is_empty():
		return {"count": 0, "min_us": 0, "p50_us": 0, "p95_us": 0, "max_us": 0}
	var sorted_values := values.duplicate()
	sorted_values.sort()
	return {
		"count": sorted_values.size(),
		"min_us": int(sorted_values[0]),
		"p50_us": _percentile(sorted_values, 50.0),
		"p95_us": _percentile(sorted_values, 95.0),
		"max_us": int(sorted_values[sorted_values.size() - 1]),
	}


func _percentile(sorted_values: Array, fraction: float) -> int:
	if sorted_values.is_empty():
		return 0
	var index := int(floor((sorted_values.size() - 1) * fraction / 100.0))
	return int(sorted_values[clampi(index, 0, sorted_values.size() - 1)])


# --- Visual zone separation UI -------------------------------------------


func _build_ui() -> void:
	_root = root
	_root.title = "DWS Planet-Zone Seam %s — Universe vs Surface Patch" % _client_id.to_upper()
	_root.size = Vector2i(980, 460)
	_root.position = Vector2i(60, 80) if _client_id == "a" else Vector2i(60, 580)

	var background := ColorRect.new()
	background.color = Color(0.03, 0.04, 0.07, 1.0)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(background)

	_hud_zone = Label.new()
	_hud_zone.position = Vector2(24, 18)
	_hud_zone.add_theme_font_size_override("font_size", 24)
	_root.add_child(_hud_zone)

	_hud_detail = Label.new()
	_hud_detail.position = Vector2(24, 56)
	_hud_detail.add_theme_font_size_override("font_size", 15)
	_root.add_child(_hud_detail)

	_hud_route = Label.new()
	_hud_route.position = Vector2(24, 82)
	_hud_route.add_theme_font_size_override("font_size", 14)
	_hud_route.add_theme_color_override("font_color", Color(0.75, 0.78, 0.85, 1.0))
	_root.add_child(_hud_route)

	_draw = Control.new()
	_draw.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_draw.draw.connect(_draw_scene)
	_root.add_child(_draw)


func _refresh_ui() -> void:
	if _finished or _hud_zone == null:
		return
	var in_patch := _last_authority == Support.AUTHORITY_B
	_hud_zone.text = ZONE_PATCH_LABEL if in_patch else ZONE_UNIVERSE_LABEL
	_hud_zone.add_theme_color_override("font_color", Color(0.45, 0.95, 0.55, 1.0) if in_patch else Color(0.5, 0.75, 1.0, 1.0))
	var pause_text := ""
	if not _pivot_pause_us.is_empty():
		pause_text = "   last pivot pause: %.1f ms" % (float(_pivot_pause_us[_pivot_pause_us.size() - 1]) / 1000.0)
	_hud_detail.text = "epoch %d   revision %d   player x = %.0f m   commands %d/%d%s" % [
		_last_state_epoch,
		int(_last_state.get("world_revision", 0)),
		float(_last_state.get("position_x", 0.0)),
		_command_index,
		COMMANDS.size(),
		pause_text,
	]
	_hud_route.text = "route: %s" % " -> ".join(_route_history.map(func(value): return "B" if value == Support.AUTHORITY_B else "A"))
	_draw.queue_redraw()


func _world_to_px(world_x: float) -> float:
	var margin := 70.0
	var width := 980.0 - 2.0 * margin
	return margin + (world_x - WORLD_MIN_X) / (WORLD_MAX_X - WORLD_MIN_X) * width


func _draw_scene() -> void:
	var top := 150.0
	var bottom := 330.0
	# Universe band (whole transect) — dark blue.
	_draw.draw_rect(Rect2(Vector2(_world_to_px(WORLD_MIN_X), top), Vector2(_world_to_px(WORLD_MAX_X) - _world_to_px(WORLD_MIN_X), bottom - top)), Color(0.10, 0.16, 0.35, 1.0))
	# Surface patch band — green.
	_draw.draw_rect(Rect2(Vector2(_world_to_px(PATCH_MIN_X), top), Vector2(_world_to_px(PATCH_MAX_X) - _world_to_px(PATCH_MIN_X), bottom - top)), Color(0.12, 0.42, 0.20, 1.0))
	# Zone labels inside the bands.
	_draw.draw_string(_default_font(), Vector2(_world_to_px(-70.0), top + 26), "UNIVERSE (SERVER A)", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.55, 0.7, 1.0, 1.0))
	_draw.draw_string(_default_font(), Vector2(_world_to_px(8.0), top + 26), "SURFACE PATCH (SERVER B)", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.7, 1.0, 0.75, 1.0))
	_draw.draw_string(_default_font(), Vector2(_world_to_px(104.0), top + 26), "UNIVERSE (SERVER A)", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.55, 0.7, 1.0, 1.0))
	# Visible zone boundaries.
	for boundary_x in [PATCH_MIN_X, PATCH_MAX_X]:
		var px := _world_to_px(boundary_x)
		_draw.draw_line(Vector2(px, top - 24), Vector2(px, bottom + 8), Color(1.0, 0.62, 0.1, 1.0), 4.0)
		_draw.draw_string(_default_font(), Vector2(px - 40, top - 34), "ZONE BOUNDARY x=%.0f" % boundary_x, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1.0, 0.72, 0.25, 1.0))
	# Items of the currently owning authority (home items only).
	for raw in _last_zone_view.get("home_items", []):
		var item: Dictionary = Dictionary(raw)
		var item_x := float(item.get("x", 0.0))
		var item_px := _world_to_px(item_x)
		_draw.draw_rect(Rect2(Vector2(item_px - 7, (top + bottom) / 2.0 - 26), Vector2(14, 14)), Color(1.0, 0.9, 0.35, 1.0))
		_draw.draw_string(_default_font(), Vector2(item_px - 22, (top + bottom) / 2.0 - 34), String(item.get("label", String(item.get("id", "")))), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.92, 0.6, 1.0))
	# Player marker.
	var player_x := float(_last_state.get("position_x", 50.0))
	var player_px := _world_to_px(player_x)
	_draw.draw_circle(Vector2(player_px, (top + bottom) / 2.0 + 12), 11.0, Color(0.4, 0.95, 1.0, 1.0))
	_draw.draw_string(_default_font(), Vector2(player_px - 26, (top + bottom) / 2.0 + 46), "PLAYER", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.6, 0.97, 1.0, 1.0))
	# Transect scale marks.
	for tick_x in [-50.0, 0.0, 50.0, 100.0, 150.0]:
		_draw.draw_string(_default_font(), Vector2(_world_to_px(tick_x) - 12, bottom + 26), "%d" % int(tick_x), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.6, 0.65, 0.75, 1.0))
	_draw.draw_string(_default_font(), Vector2(24, bottom + 52), "Items shown = home items of the CURRENT owning server (what the client can see)", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.55, 0.6, 0.7, 1.0))


func _default_font() -> Font:
	return ThemeDB.fallback_font
