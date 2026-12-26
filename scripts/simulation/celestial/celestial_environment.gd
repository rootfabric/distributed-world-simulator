extends RefCounted

## Pure, renderer-free celestial observer geometry over the existing FrameGraph.
## All relative vectors are computed in root coordinates (double precision in the
## project Godot build) before being rotated into the requested observer frame.
## Frame states are memoized per sample on preallocated inline arrays so shared
## ancestors are sampled once and unrelated star systems are never touched.

const SCHEMA: String = "planet_simulator.celestial_environment.v1"
const OPTICS_PATH: String = "res://config/planets/celestial_optics.json"

var celestial_system
var optics_config: Dictionary = {}
var last_provider_calls: int = 0
var total_samples: int = 0

var _body_inertial_frames: Dictionary = {}
var _body_fixed_frames: Dictionary = {}
var _body_inertial_idx: Dictionary = {}
var _body_fixed_idx: Dictionary = {}
var _body_radii: Dictionary = {}
var _body_is_star: Dictionary = {}

# Integer-indexed frame graph tables (built once at setup).
var _f_count: int = 0
var _f_parent: PackedInt32Array = PackedInt32Array()
var _f_provider: Array = []
var _f_orbit_provider: Array = []
var _f_rot_provider: Array = []
var _f_tidal: PackedByteArray = PackedByteArray()
var _f_rot_cfg: Array = []

# Per-sample inline memoization slots (reused across calls, no per-call alloc).
var _c_origin: Array = []
var _c_basis: Array = []
var _c_op: Array = []
var _c_vp: Array = []
var _c_stamp: PackedInt32Array = PackedInt32Array()
var _c_has_raw: PackedByteArray = PackedByteArray()
var _chain_buf: PackedInt32Array = PackedInt32Array()
var _sample_stamp: int = 0
var _cur_time_s: float = 0.0
var _frame_index_map: Dictionary = {}
var _default_light_source_id: String = ""


func setup(
	celestial_system_reference,
	optics_reference: Dictionary = {}
) -> bool:
	celestial_system = celestial_system_reference
	optics_config = (
		optics_reference.duplicate(true)
		if not optics_reference.is_empty()
		else _load_json(OPTICS_PATH)
	)
	_body_inertial_frames.clear()
	_body_fixed_frames.clear()
	_body_inertial_idx.clear()
	_body_fixed_idx.clear()
	_body_radii.clear()
	_body_is_star.clear()
	_frame_index_map.clear()
	if celestial_system == null or celestial_system.frame_graph == null:
		return false
	var graph = celestial_system.frame_graph
	var frame_keys: Array = graph.frames.keys()
	frame_keys.sort()
	_f_count = frame_keys.size()
	_f_parent = PackedInt32Array()
	_f_parent.resize(_f_count)
	_f_provider.resize(_f_count)
	_f_orbit_provider.resize(_f_count)
	_f_rot_provider.resize(_f_count)
	_f_tidal = PackedByteArray()
	_f_tidal.resize(_f_count)
	_f_rot_cfg.resize(_f_count)
	_c_origin.resize(_f_count)
	_c_basis.resize(_f_count)
	_c_op.resize(_f_count)
	_c_vp.resize(_f_count)
	_c_stamp = PackedInt32Array()
	_c_stamp.resize(_f_count)
	_c_has_raw = PackedByteArray()
	_c_has_raw.resize(_f_count)
	_chain_buf = PackedInt32Array()
	_chain_buf.resize(_f_count + 8)
	_sample_stamp = 0
	var index_of: Dictionary = {}
	for i in range(_f_count):
		index_of[String(frame_keys[i])] = i
		_frame_index_map[String(frame_keys[i])] = i
	for i in range(_f_count):
		var fid: String = String(frame_keys[i])
		var definition: Dictionary = graph.frames[fid]
		var parent_id: String = String(definition.get("parent_id", ""))
		_f_parent[i] = int(index_of.get(parent_id, -1))
		var provider = definition.get("provider")
		_f_provider[i] = provider
		var orbit_provider = provider.get("origin_provider") if provider != null else null
		var rot_provider = provider.get("rotation_provider") if provider != null else null
		# Standard inertial frame: orbit origin, identity rotation to parent.
		_f_orbit_provider[i] = (
			orbit_provider if (orbit_provider != null and rot_provider == null) else null
		)
		# Standard fixed frame: null origin, rotation relative to inertial parent.
		_f_rot_provider[i] = (
			rot_provider if (rot_provider != null and orbit_provider == null) else null
		)
		var is_tidal: bool = (
			_f_rot_provider[i] != null
			and String(rot_provider.get("provider_type")) == "tidally_locked"
		)
		_f_tidal[i] = 1 if is_tidal else 0
		_f_rot_cfg[i] = rot_provider.config if is_tidal else {}
	for body_id_value in celestial_system.all_bodies.keys():
		var body_id: String = String(body_id_value)
		var body: Dictionary = celestial_system.all_bodies.get(body_id, {})
		var inertial_id: String = celestial_system.get_body_inertial_frame_id(body_id)
		var fixed_id: String = celestial_system.get_body_fixed_frame_id(body_id)
		_body_inertial_frames[body_id] = inertial_id
		_body_fixed_frames[body_id] = fixed_id
		_body_inertial_idx[body_id] = int(index_of.get(inertial_id, -1))
		_body_fixed_idx[body_id] = int(index_of.get(fixed_id, -1))
		_body_radii[body_id] = float(body.get("radius_m", 0.0))
		_body_is_star[body_id] = bool(body.get("is_light_source", false))
	_default_light_source_id = _compute_default_light_source()
	return true


func resolve_light_source_id(preferred_id: String = "") -> String:
	if not preferred_id.is_empty() and celestial_system.all_bodies.has(preferred_id):
		if bool(_body_is_star.get(preferred_id, false)) or _default_light_source_id.is_empty():
			return preferred_id
	return _default_light_source_id


func current_time_s() -> float:
	if celestial_system != null and celestial_system.has_method("get_current_time_s"):
		return float(celestial_system.get_current_time_s())
	return 0.0


func sample_for_body(
	body_id: String,
	position_m: Vector3,
	local_up: Vector3,
	target_ids: Array,
	sample_time_s: float = INF
) -> Dictionary:
	if celestial_system == null:
		return {"schema": SCHEMA, "valid": false, "targets": {}}
	var t: float = current_time_s() if sample_time_s == INF else sample_time_s
	return sample(
		{
			"frame_id": celestial_system.get_body_fixed_frame_id(body_id),
			"position_m": position_m,
			"local_up": local_up,
			"reference_body_id": body_id,
		},
		target_ids,
		t
	)


func _day_span_s(body_id: String) -> float:
	if celestial_system == null or not celestial_system.all_bodies.has(body_id):
		return 86164.0905
	var body: Dictionary = celestial_system.all_bodies.get(body_id, {})
	var rot: Dictionary = body.get("rotation", {})
	var orbit: Dictionary = body.get("orbit", {})
	var period: float = float(rot.get("period_s", orbit.get("period_s", 86164.0905)))
	if String(rot.get("type", "")) == "tidally_locked":
		# Solar day on a tidally locked body is the synodic period, slightly
		# longer than its sidereal orbital period.
		return period * 1.12
	return maxf(60.0, period)


func _sun_sine_at(body_id: String, position_m: Vector3, local_up: Vector3, t: float) -> float:
	var s: Dictionary = sample_for_body(body_id, position_m, local_up, [], t)
	return float(s.get("star_elevation_sine", 0.0)) if bool(s.get("valid", false)) else 0.0


## Finds the time nearest to from_time_s for a solar preset:
## morning (elevation sine 0.35 rising), noon (daily max), sunset (0.04 falling),
## night (minimum elevation / deep night).
func seek_sun_preset_time(
	body_id: String,
	position_m: Vector3,
	local_up: Vector3,
	preset_name: String,
	from_time_s: float
) -> float:
	var preset: String = preset_name.strip_edges().to_lower()
	match preset:
		"утро", "рассвет":
			preset = "morning"
		"день", "полдень":
			preset = "noon"
		"вечер", "закат":
			preset = "sunset"
		"ночь", "полночь":
			preset = "night"
	var span: float = _day_span_s(body_id)
	var half: float = span * 0.5
	var window_start: float = from_time_s - half
	var window_end: float = from_time_s + half
	var steps: int = 160
	var dt: float = (window_end - window_start) / float(steps)
	if preset == "noon" or preset == "night":
		var find_max: bool = preset == "noon"
		var best_t: float = window_start
		var best_v: float = _sun_sine_at(body_id, position_m, local_up, window_start)
		for i in range(steps + 1):
			var t_i: float = window_start + float(i) * dt
			var v: float = _sun_sine_at(body_id, position_m, local_up, t_i)
			if (find_max and v > best_v) or (not find_max and v < best_v):
				best_v = v
				best_t = t_i
		# Golden-section refinement on local bracket around best_t.
		var a: float = best_t - dt
		var b: float = best_t + dt
		var gr: float = (sqrt(5.0) - 1.0) * 0.5
		var c: float = b - gr * (b - a)
		var d: float = a + gr * (b - a)
		var fc: float = _sun_sine_at(body_id, position_m, local_up, c)
		var fd: float = _sun_sine_at(body_id, position_m, local_up, d)
		for _it in range(24):
			var go_right: bool = (fc < fd) if find_max else (fc > fd)
			if go_right:
				a = c
				c = d
				fc = fd
				d = a + gr * (b - a)
				fd = _sun_sine_at(body_id, position_m, local_up, d)
			else:
				b = d
				d = c
				fd = fc
				c = b - gr * (b - a)
				fc = _sun_sine_at(body_id, position_m, local_up, c)
		return (a + b) * 0.5

	# Adapt crossing target to the site's attainable daily maximum so high
	# latitude winter still gets a true rising/setting morning/sunset crossing.
	var max_day_sine: float = -1.0
	for i in range(steps + 1):
		var tv: float = window_start + float(i) * dt
		max_day_sine = maxf(max_day_sine, _sun_sine_at(body_id, position_m, local_up, tv))
	var target_sine: float = (
		minf(0.35, max_day_sine * 0.55) if preset == "morning"
		else minf(0.04, max_day_sine * 0.25)
	)
	if max_day_sine < 0.03:
		return seek_sun_preset_time(
			body_id, position_m, local_up, "night" if preset == "night" else "noon", from_time_s
		)
	var rising: bool = preset == "morning"
	var best_crossing: float = from_time_s
	var found: bool = false
	var prev_t: float = window_start
	var prev_s: float = _sun_sine_at(body_id, position_m, local_up, prev_t)
	for i in range(1, steps + 1):
		var cur_t: float = window_start + float(i) * dt
		var cur_s: float = _sun_sine_at(body_id, position_m, local_up, cur_t)
		var crossed: bool = (
			(prev_s <= target_sine and cur_s >= target_sine) if rising
			else (prev_s >= target_sine and cur_s <= target_sine)
		)
		if crossed:
			var lo: float = prev_t
			var hi: float = cur_t
			for _b in range(20):
				var mid: float = (lo + hi) * 0.5
				var sm: float = _sun_sine_at(body_id, position_m, local_up, mid)
				if (sm < target_sine) == rising:
					lo = mid
				else:
					hi = mid
			var hit: float = (lo + hi) * 0.5
			if not found or absf(hit - from_time_s) < absf(best_crossing - from_time_s):
				best_crossing = hit
				found = true
		prev_t = cur_t
		prev_s = cur_s
	if found:
		return best_crossing
	# Polar day/night fallback: brightest instant of the window for daytime
	# presets, darkest instant for night.
	return seek_sun_preset_time(
		body_id,
		position_m,
		local_up,
		"noon" if preset != "night" else "night",
		from_time_s
	)


## Finds next new moon (target_lit_fraction=0), full moon (=1) or quarter
## crossing (=0.5 with waxing true/false) at or after from_time_s (from_time_s
## itself is checked first at i = 0).
func seek_moon_phase_time(
	body_id: String,
	position_m: Vector3,
	local_up: Vector3,
	moon_id: String,
	target_lit_fraction: float,
	waxing: bool,
	from_time_s: float
) -> float:
	var moon_t: float = 2360591.5
	if celestial_system != null and celestial_system.all_bodies.has(moon_id):
		moon_t = maxf(
			3600.0,
			float(celestial_system.all_bodies[moon_id].get("orbit", {}).get("period_s", moon_t))
		)
	var window_s: float = moon_t * 1.2
	var steps: int = 240
	var dt: float = window_s / float(steps)
	if target_lit_fraction <= 0.02 or target_lit_fraction >= 0.98:
		var find_max: bool = target_lit_fraction >= 0.5
		var best_t: float = from_time_s + window_s * 0.5
		var best_v: float = -1.0 if find_max else 2.0
		for i in range(steps + 1):
			var t: float = from_time_s + float(i) * dt
			var s: Dictionary = sample_for_body(body_id, position_m, local_up, [moon_id], t)
			var f: float = float(s.targets[moon_id].lit_fraction) if s.targets.has(moon_id) else 0.0
			if (find_max and f > best_v) or (not find_max and f < best_v):
				best_v = f
				best_t = t
		var a: float = maxf(from_time_s, best_t - dt)
		var b: float = best_t + dt
		var gr: float = (sqrt(5.0) - 1.0) * 0.5
		var c: float = b - gr * (b - a)
		var d: float = a + gr * (b - a)
		var fc: float = float(sample_for_body(body_id, position_m, local_up, [moon_id], c).targets[moon_id].lit_fraction)
		var fd: float = float(sample_for_body(body_id, position_m, local_up, [moon_id], d).targets[moon_id].lit_fraction)
		for _it in range(24):
			var go_right: bool = (fc < fd) if find_max else (fc > fd)
			if go_right:
				a = c
				c = d
				fc = fd
				d = a + gr * (b - a)
				fd = float(sample_for_body(body_id, position_m, local_up, [moon_id], d).targets[moon_id].lit_fraction)
			else:
				b = d
				d = c
				fd = fc
				c = b - gr * (b - a)
				fc = float(sample_for_body(body_id, position_m, local_up, [moon_id], c).targets[moon_id].lit_fraction)
		return (a + b) * 0.5

	var prev_t: float = from_time_s
	var prev_s: Dictionary = sample_for_body(body_id, position_m, local_up, [moon_id], prev_t)
	var prev_f: float = float(prev_s.targets[moon_id].lit_fraction) if prev_s.targets.has(moon_id) else 0.0
	for i in range(1, steps + 1):
		var cur_t: float = from_time_s + float(i) * dt
		var cur_s: Dictionary = sample_for_body(body_id, position_m, local_up, [moon_id], cur_t)
		var cur_f: float = float(cur_s.targets[moon_id].lit_fraction) if cur_s.targets.has(moon_id) else 0.0
		var crosses: bool = (
			(prev_f <= target_lit_fraction and cur_f >= target_lit_fraction) if waxing
			else (prev_f >= target_lit_fraction and cur_f <= target_lit_fraction)
		)
		if crosses:
			var lo: float = prev_t
			var hi: float = cur_t
			for _b in range(22):
				var mid: float = (lo + hi) * 0.5
				var ms: Dictionary = sample_for_body(body_id, position_m, local_up, [moon_id], mid)
				var mf: float = float(ms.targets[moon_id].lit_fraction) if ms.targets.has(moon_id) else 0.0
				if (mf < target_lit_fraction) == waxing:
					lo = mid
				else:
					hi = mid
			return (lo + hi) * 0.5
		prev_t = cur_t
		prev_f = cur_f
	return from_time_s


## Like seek_moon_phase_time, but nudges time within a small window around the
## exact phase so the Moon is above the observer's horizon. Because lit_fraction
## evolves over the synodic month, the returned lit_fraction can deviate slightly
## from target_lit_fraction (typically within ~0.03–0.05 for quarter phases).
func seek_visible_moon_phase_time(
	body_id: String,
	position_m: Vector3,
	local_up: Vector3,
	moon_id: String,
	target_lit_fraction: float,
	waxing: bool,
	from_time_s: float,
	min_elevation_sine: float = 0.3,
	max_sun_sine: float = 2.0
) -> float:
	var phase_t: float = seek_moon_phase_time(
		body_id, position_m, local_up, moon_id, target_lit_fraction, waxing, from_time_s
	)
	var up_n: Vector3 = local_up.normalized()
	var window_s: float = _day_span_s(body_id) * 0.52
	var steps: int = 96
	var dt: float = (2.0 * window_s) / float(steps)
	var best_t: float = phase_t
	var best_score: float = -INF
	var found_good: bool = false
	var best_good_t: float = phase_t
	var best_good_dist: float = INF
	var found_sky: bool = false
	var best_sky_t: float = phase_t
	var best_sky_dist: float = INF
	for i in range(steps + 1):
		var t: float = (phase_t - window_s) + float(i) * dt
		var s: Dictionary = sample_for_body(body_id, position_m, local_up, [moon_id], t)
		if not s.targets.has(moon_id):
			continue
		var m_dir: Vector3 = s.targets[moon_id].direction
		var elev_sin: float = up_n.dot(m_dir)
		if elev_sin > best_score:
			best_score = elev_sin
			best_t = t
		if elev_sin >= min_elevation_sine:
			var dist: float = absf(t - phase_t)
			if not found_good or dist < best_good_dist:
				found_good = true
				best_good_dist = dist
				best_good_t = t
		if elev_sin >= min_elevation_sine and float(s.get("star_elevation_sine", 0.0)) <= max_sun_sine:
			var dist2: float = absf(t - phase_t)
			if not found_sky or dist2 < best_sky_dist:
				found_sky = true
				best_sky_dist = dist2
				best_sky_t = t
	if found_sky:
		return best_sky_t
	if found_good:
		return best_good_t
	# Fallback (e.g. polar orbit geometry): highest Moon within the window.
	return best_t if best_score > -INF else phase_t


func _compute_default_light_source() -> String:
	var explicit_stars: Array[String] = []
	var source_keys: Array = celestial_system.body_order
	if not source_keys is Array or source_keys.is_empty():
		source_keys = celestial_system.all_bodies.keys()
	for body_id_value in source_keys:
		var body_id: String = String(body_id_value)
		if bool(_body_is_star.get(body_id, false)):
			explicit_stars.append(body_id)
	var configured_primary: String = String(optics_config.get("primary_light_body_id", "sun"))
	if not explicit_stars.is_empty():
		if configured_primary in explicit_stars:
			return configured_primary
		return explicit_stars[0]
	var fallback_ids: Array = optics_config.get("fallback_light_source_ids", ["sun"])
	for fallback_value in fallback_ids:
		var fallback_id: String = String(fallback_value)
		if celestial_system.all_bodies.has(fallback_id):
			return fallback_id
	return ""


## observer:
##   frame_id (String) — frame of position_m and local_up.
##   position_m (Vector3) — observer position in frame_id, metres.
##   local_up (Vector3, optional) — local zenith direction in frame_id.
##   reference_body_id (String, optional) — body used for radial local_up when
##     local_up is omitted and as a default star occluder.
##   occluder_ids (Array, optional) — body IDs tested for star ray occlusion.
func sample(
	observer: Dictionary,
	target_ids: Array,
	time_s: float,
	star_id: String = ""
) -> Dictionary:
	last_provider_calls = 0
	total_samples += 1
	_sample_stamp += 1
	if _sample_stamp >= 2000000000:
		_sample_stamp = 1
		_c_stamp.fill(0)
	_cur_time_s = time_s
	if celestial_system == null or celestial_system.frame_graph == null:
		return {"schema": SCHEMA, "valid": false, "time_s": time_s, "provider_calls": 0, "targets": {}}
	var frame_id: String = String(observer.get("frame_id", celestial_system.get_root_frame_id()))
	var observer_idx: int = int(_frame_index_map.get(frame_id, -1))
	if observer_idx < 0:
		return {"schema": SCHEMA, "valid": false, "time_s": time_s, "provider_calls": 0, "targets": {}}
	_resolve_frame(observer_idx)
	var observer_origin_root: Vector3 = _c_origin[observer_idx]
	var observer_basis_root: Basis = _c_basis[observer_idx]
	var position_in_frame: Vector3 = observer.get("position_m", Vector3.ZERO)
	if not is_finite(position_in_frame.x) or not is_finite(position_in_frame.y) or not is_finite(position_in_frame.z):
		return {"schema": SCHEMA, "valid": false, "time_s": time_s, "provider_calls": 0, "targets": {}}
	var observer_root: Vector3 = observer_origin_root + observer_basis_root * position_in_frame
	var reference_body_id: String = String(observer.get("reference_body_id", ""))
	var local_up_in_frame := Vector3.ZERO
	var has_local_up: bool = false
	if observer.get("local_up", null) is Vector3:
		var up_value: Vector3 = observer.get("local_up")
		if up_value.length_squared() > 1.0e-12:
			local_up_in_frame = up_value.normalized()
			has_local_up = true
	if not has_local_up and _body_inertial_idx.has(reference_body_id):
		var ref_idx: int = int(_body_inertial_idx[reference_body_id])
		if ref_idx >= 0:
			_resolve_frame(ref_idx)
			var radial_root: Vector3 = observer_root - (_c_origin[ref_idx] as Vector3)
			if radial_root.length_squared() > 1.0e-6:
				local_up_in_frame = (observer_basis_root.transposed() * radial_root).normalized()
				has_local_up = local_up_in_frame.length_squared() > 0.5

	var resolved_star: String = resolve_light_source_id(star_id)
	var star_root := Vector3.ZERO
	var direction_to_star := Vector3.UP
	var solar_radius_ratio := 0.0
	var star_idx: int = int(_body_inertial_idx.get(resolved_star, -1))
	if not resolved_star.is_empty() and star_idx >= 0:
		_resolve_frame(star_idx)
		star_root = _c_origin[star_idx]
		var to_star_root: Vector3 = star_root - observer_root
		if to_star_root.length_squared() > 1.0e-12:
			direction_to_star = (observer_basis_root.transposed() * to_star_root).normalized()
			solar_radius_ratio = minf(1., float(_body_radii.get(resolved_star, 0.)) / to_star_root.length())
	var observer_inv_basis: Basis = observer_basis_root.transposed()

	var occluder_ids: Array[String] = []
	var occluder_seen: Dictionary = {}
	var explicit_occluders: Array = observer.get("occluder_ids", [])
	if not explicit_occluders.is_empty():
		for occluder_value in explicit_occluders:
			_add_unique_body(String(occluder_value), occluder_ids, occluder_seen)
	else:
		if not reference_body_id.is_empty():
			_add_unique_body(reference_body_id, occluder_ids, occluder_seen)

	var star_occluded: bool = false
	if not resolved_star.is_empty():
		var seen_targets: Dictionary = {}
		for target_value in target_ids:
			var target_id: String = String(target_value)
			if target_id.is_empty() or seen_targets.has(target_id):
				continue
			seen_targets[target_id] = true
			var t_idx: int = int(_body_inertial_idx.get(target_id, -1))
			if t_idx >= 0:
				_resolve_frame(t_idx)
			if explicit_occluders.is_empty() and not bool(_body_is_star.get(target_id, false)):
				_add_unique_body(target_id, occluder_ids, occluder_seen)
		star_occluded = _ray_blocked_by_bodies(
			observer_root, star_root, occluder_ids, {}, time_s
		)

	var targets_out: Dictionary = {}
	var emitted: Dictionary = {}
	for target_value in target_ids:
		var target_id: String = String(target_value)
		if emitted.has(target_id) or not _body_inertial_idx.has(target_id):
			continue
		emitted[target_id] = true
		var inertial_idx: int = int(_body_inertial_idx[target_id])
		var fixed_idx: int = int(_body_fixed_idx.get(target_id, -1))
		_resolve_frame(inertial_idx)
		if fixed_idx >= 0:
			_resolve_frame(fixed_idx)
		var body_center_root: Vector3 = _c_origin[inertial_idx]
		var delta_root: Vector3 = body_center_root - observer_root
		var distance_m: float = delta_root.length()
		var direction_in_frame: Vector3 = (
			(observer_inv_basis * delta_root).normalized()
			if distance_m > 1.0e-9
			else Vector3.UP
		)
		var radius_m: float = float(_body_radii.get(target_id, 0.0))
		var angular_radius: float = asin(clampf(
			radius_m / maxf(distance_m, radius_m + 0.001),
			0.0,
			0.999999
		)) if radius_m > 0.0 else 0.0
		var lit_fraction: float = 0.0
		var body_to_star_in_frame: Vector3 = direction_to_star
		if not resolved_star.is_empty() and distance_m > 1.0e-9:
			var to_star_body: Vector3 = star_root - body_center_root
			if to_star_body.length_squared() > 1.0e-12:
				var s_unit: Vector3 = to_star_body.normalized()
				lit_fraction = clampf((1.0 + s_unit.dot((-delta_root) / distance_m)) * 0.5, 0.0, 1.0)
				body_to_star_in_frame = (observer_inv_basis * s_unit).normalized()
		var body_fixed_basis: Basis = _c_basis[fixed_idx] if fixed_idx >= 0 else _c_basis[inertial_idx]
		var basis_in_frame: Basis = (observer_inv_basis * body_fixed_basis).orthonormalized()
		var body_star_occluded: bool = false
		if not resolved_star.is_empty() and not bool(_body_is_star.get(target_id, false)):
			var exclude_one: Dictionary = {target_id: true}
			body_star_occluded = _ray_blocked_by_bodies(
				body_center_root, star_root, occluder_ids, exclude_one, time_s
			)
		targets_out[target_id] = {
			"id": target_id,
			"direction": direction_in_frame,
			"distance_m": distance_m,
			"angular_radius_rad": angular_radius,
			"lit_fraction": lit_fraction,
			"to_star_direction": body_to_star_in_frame,
			"basis_in_frame": basis_in_frame,
			"is_light_source": bool(_body_is_star.get(target_id, false)),
			"body_star_occluded": body_star_occluded,
		}

	return {
		"schema": SCHEMA,
		"valid": true,
		"time_s": time_s,
		"frame_id": frame_id,
		"star_id": resolved_star,
		"solar_radius_ratio": solar_radius_ratio,
		"direction_to_star": direction_to_star,
		"star_elevation_sine": (local_up_in_frame.dot(direction_to_star) if has_local_up else 0.0),
		"has_local_up": has_local_up,
		"local_up": local_up_in_frame,
		"star_occluded": star_occluded,
		"provider_calls": last_provider_calls,
		"targets": targets_out,
	}


## Integral lunar-light contribution for ambient/surface shading (not for the
## lunar disc shader, which lights per fragment).
func compute_moonlight(
	sample_result: Dictionary,
	moon_id: String = "moon"
) -> Dictionary:
	var moon_config: Dictionary = optics_config.get("moon_light", {})
	if not bool(moon_config.get("enabled", true)) or not sample_result.get("valid", false):
		return {"enabled": false, "brightness": 0.0, "direction": Vector3.ZERO, "elevation_sine": 0.0, "eclipsed": false}
	var targets: Dictionary = sample_result.get("targets", {})
	if not targets.has(moon_id):
		return {"enabled": false, "brightness": 0.0, "direction": Vector3.ZERO, "elevation_sine": 0.0, "eclipsed": false}
	var moon_data: Dictionary = targets[moon_id]
	var direction: Vector3 = moon_data.get("direction", Vector3.UP)
	var lit_fraction: float = clampf(float(moon_data.get("lit_fraction", 0.0)), 0.0, 1.0)
	var eclipsed: bool = bool(moon_data.get("body_star_occluded", false))
	var elevation_sine: float = 0.0
	var altitude_factor: float = 1.0
	if bool(sample_result.get("has_local_up", false)):
		var local_up: Vector3 = sample_result.get("local_up", Vector3.UP)
		elevation_sine = local_up.dot(direction)
		altitude_factor = smoothstep(-0.02, 0.12, elevation_sine)
	var phase_brightness: float = pow(lit_fraction, 1.35)
	var brightness: float = float(moon_config.get("max_surface_contribution", 0.14)) \
		* phase_brightness * altitude_factor * (0.0 if eclipsed else 1.0)
	return {
		"enabled": true,
		"brightness": brightness,
		"direction": direction,
		"elevation_sine": elevation_sine,
		"lit_fraction": lit_fraction,
		"phase_brightness": phase_brightness,
		"eclipsed": eclipsed,
	}


func sun_light_state(sun_elevation_sine: float, base_energy: float = -1.0) -> Dictionary:
	var sun_config: Dictionary = optics_config.get("sun_light", {})
	var twilight_start: float = float(sun_config.get("twilight_start_sine", 0.32))
	var horizon_sine: float = float(sun_config.get("horizon_sine", -0.04))
	var night_cutoff: float = float(sun_config.get("night_cutoff_sine", -0.16))
	var energy_curve: float = smoothstep(horizon_sine, minf(twilight_start, 0.18), sun_elevation_sine)
	var day_color := _color_from_value(sun_config.get("day_color", [1.0, 0.976, 0.935, 1.0]))
	var sunset_color := _color_from_value(sun_config.get("sunset_color", [1.0, 0.55, 0.26, 1.0]))
	var sunset_mix: float = smoothstep(0.0, 0.28, sun_elevation_sine)
	var full_energy: float = base_energy if base_energy >= 0.0 else float(sun_config.get("day_energy", 1.35))
	return {
		"energy": full_energy * energy_curve,
		"color": sunset_color.lerp(day_color, sunset_mix),
		"energy_factor": energy_curve,
		"day_factor": smoothstep(horizon_sine, twilight_start, sun_elevation_sine),
		"night_factor": 1.0 - smoothstep(night_cutoff, horizon_sine, sun_elevation_sine),
	}


func ambient_light_state(
	sun_elevation_sine: float,
	moonlight_contribution: float = 0.0
) -> Dictionary:
	var ambient_config: Dictionary = optics_config.get("ambient", {})
	var moon_config: Dictionary = optics_config.get("moon_light", {})
	var day_t: float = smoothstep(0.02, 0.32, sun_elevation_sine)
	var night_t: float = 1.0 - smoothstep(-0.16, 0.02, sun_elevation_sine)
	var twilight_t: float = clampf(1.0 - day_t - night_t, 0.0, 1.0)
	var day_color := _color_from_value(ambient_config.get("day_color", [0.68, 0.75, 0.86, 1.0]))
	var twilight_color := _color_from_value(ambient_config.get("twilight_color", [0.43, 0.37, 0.45, 1.0]))
	var night_color := _color_from_value(ambient_config.get("night_color", [0.15, 0.2, 0.33, 1.0]))
	var color: Color = day_color * day_t + twilight_color * twilight_t + night_color * night_t
	color.a = 1.0
	var energy: float = (
		float(ambient_config.get("day_energy", 0.54)) * day_t
		+ float(ambient_config.get("twilight_energy", 0.3)) * twilight_t
		+ float(ambient_config.get("night_energy", 0.12)) * night_t
	)
	if moonlight_contribution > 0.0 and night_t > 0.0:
		var moon_color := _color_from_value(moon_config.get("color", [0.58, 0.69, 0.94, 1.0]))
		var blend: float = clampf(moonlight_contribution / 0.14, 0.0, 1.0) * night_t * 0.65
		color = color.lerp(moon_color, blend)
		color.a = 1.0
		energy += moonlight_contribution * night_t
	return {
		"color": color,
		"energy": energy,
		"day_t": day_t,
		"twilight_t": twilight_t,
		"night_t": night_t,
	}


static func sun_light_basis(direction_to_star: Vector3) -> Basis:
	var dir: Vector3 = direction_to_star.normalized() if direction_to_star.length_squared() > 1.0e-12 else Vector3.UP
	var up_hint := Vector3.RIGHT if absf(dir.y) > 0.98 else Vector3.UP
	return Basis.looking_at(-dir, up_hint).orthonormalized()


## Common epoch for terrain charts, physical bodies and the flight camera.
func flight_frames(time_s: float) -> Dictionary:
	if celestial_system == null or not is_finite(time_s):
		return {}
	_sample_stamp += 1
	if _sample_stamp >= 2000000000:
		_sample_stamp = 1
		_c_stamp.fill(0)
	_cur_time_s = time_s
	var frames := {}
	for id in ["earth", "moon", "sun"]:
		var idx := int(_body_fixed_idx.get(id, -1))
		if idx < 0:
			return {}
		_resolve_frame(idx)
		frames[id] = Transform3D(_c_basis[idx], _c_origin[idx])
	return frames


func _resolve_frame(idx: int) -> void:
	if idx < 0 or _c_stamp[idx] == _sample_stamp:
		return
	var n_chain: int = 0
	var cursor: int = idx
	while cursor >= 0 and _c_stamp[cursor] != _sample_stamp:
		_chain_buf[n_chain] = cursor
		n_chain += 1
		cursor = _f_parent[cursor]
	for k in range(n_chain - 1, -1, -1):
		_eval_frame(_chain_buf[k])


func _eval_frame(i: int) -> void:
	var p: int = _f_parent[i]
	if p < 0:
		_c_origin[i] = Vector3.ZERO
		_c_basis[i] = Basis.IDENTITY
		_c_op[i] = Vector3.ZERO
		_c_vp[i] = Vector3.ZERO
		_c_has_raw[i] = 0
		_c_stamp[i] = _sample_stamp
		return
	var parent_basis: Basis = _c_basis[p]
	var parent_origin: Vector3 = _c_origin[p]
	if _f_orbit_provider[i] != null:
		# Standard body inertial frame: sample its Kepler/static orbit once.
		last_provider_calls += 1
		var orbit_state: Dictionary = _f_orbit_provider[i].sample_state(_cur_time_s)
		var op: Vector3 = orbit_state.get("position_m", Vector3.ZERO)
		var vp: Vector3 = orbit_state.get("velocity_mps", Vector3.ZERO)
		_c_op[i] = op
		_c_vp[i] = vp
		_c_has_raw[i] = 1
		_c_origin[i] = parent_origin + parent_basis * op
		_c_basis[i] = parent_basis
	elif _f_rot_provider[i] != null:
		# Standard body fixed frame: origin coincides with inertial centre.
		var rot_basis := Basis.IDENTITY
		if _f_tidal[i] == 1 and _c_has_raw[p] == 1:
			rot_basis = _tidally_locked_basis(_f_rot_cfg[i], _c_op[p] as Vector3, _c_vp[p] as Vector3)
		else:
			last_provider_calls += 1
			var rot_state: Dictionary = _f_rot_provider[i].sample_state(_cur_time_s)
			rot_basis = rot_state.get("basis_parent_from_child", Basis.IDENTITY)
		_c_origin[i] = parent_origin
		_c_basis[i] = (parent_basis * rot_basis).orthonormalized()
		_c_op[i] = Vector3.ZERO
		_c_vp[i] = Vector3.ZERO
		_c_has_raw[i] = 0
	else:
		last_provider_calls += 1
		var child_state: Dictionary = _f_provider[i].sample_state(_cur_time_s)
		var op2: Vector3 = child_state.get("origin_parent_m", Vector3.ZERO)
		var offset_root: Vector3 = parent_basis * op2
		_c_origin[i] = parent_origin + offset_root
		_c_basis[i] = (parent_basis * child_state.get("basis_parent_from_child", Basis.IDENTITY)).orthonormalized()
		_c_op[i] = op2
		_c_vp[i] = child_state.get("linear_velocity_parent_mps", Vector3.ZERO)
		_c_has_raw[i] = 0
	_c_stamp[i] = _sample_stamp


static func _tidally_locked_basis(
	rot_config: Dictionary,
	position: Vector3,
	velocity: Vector3
) -> Basis:
	if position.length_squared() < 0.000001:
		return Basis.IDENTITY
	var x_axis: Vector3 = (-position).normalized()
	var y_axis: Vector3 = position.cross(velocity)
	if y_axis.length_squared() < 0.000001:
		y_axis = Vector3.UP
	y_axis = y_axis.normalized()
	var z_axis: Vector3 = x_axis.cross(y_axis)
	if z_axis.length_squared() < 0.000001:
		z_axis = x_axis.cross(Vector3.UP)
	if z_axis.length_squared() < 0.000001:
		z_axis = x_axis.cross(Vector3.RIGHT)
	z_axis = z_axis.normalized()
	y_axis = z_axis.cross(x_axis).normalized()
	var basis := Basis(x_axis, y_axis, z_axis).orthonormalized()
	var phase_offset: float = deg_to_rad(float(rot_config.get("phase_offset_deg", 0.0)))
	if not is_zero_approx(phase_offset):
		basis = (basis * Basis(Vector3.UP, phase_offset)).orthonormalized()
	return basis


func _ray_blocked_by_bodies(
	origin_root: Vector3,
	target_root: Vector3,
	body_ids: Array[String],
	exclude_ids: Dictionary,
	_unused_time_s: float
) -> bool:
	var delta: Vector3 = target_root - origin_root
	var distance: float = delta.length()
	if distance <= 1.0e-6:
		return false
	var direction: Vector3 = delta / distance
	for body_id in body_ids:
		if exclude_ids.has(body_id):
			continue
		var radius: float = float(_body_radii.get(body_id, 0.0))
		if radius <= 0.0:
			continue
		var idx: int = int(_body_inertial_idx.get(body_id, -1))
		if idx < 0:
			continue
		_resolve_frame(idx)
		var center: Vector3 = _c_origin[idx]
		var oc: Vector3 = origin_root - center
		if oc.length_squared() <= radius * radius:
			continue
		var b: float = oc.dot(direction)
		if b >= 0.0:
			continue
		var c: float = oc.length_squared() - radius * radius
		var discriminant: float = b * b - c
		if discriminant < 0.0:
			continue
		var t_near: float = -b - sqrt(discriminant)
		if t_near > 0.0 and t_near < distance:
			return true
	return false


static func _add_unique_body(
	body_id: String,
	list: Array[String],
	seen: Dictionary
) -> void:
	if body_id.is_empty() or seen.has(body_id):
		return
	seen[body_id] = true
	list.append(body_id)


static func _color_from_value(value) -> Color:
	if value is Color:
		return value
	if value is Array and value.size() >= 3:
		return Color(
			float(value[0]),
			float(value[1]),
			float(value[2]),
			float(value[3]) if value.size() >= 4 else 1.0
		)
	return Color.WHITE


static func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
